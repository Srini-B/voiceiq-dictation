#if DEBUG && targetEnvironment(simulator)
import UIKit
import VoiceIQBridge

/// Measures what the keyboard can know about a host field, for
/// `scripts/draft-probe/`. Debug Simulator builds only: no Release, device or
/// TestFlight build contains it.
///
/// A script writes a command to `probe/cmd.json` in the App Group container;
/// the probe runs it and appends what it saw to `probe/log.jsonl`, one JSON
/// object a line, then writes the command's id to `probe/done`. A command is
/// a list of steps. Each step's ops run in one run-loop turn, and the next
/// step starts `thenMs` later on a new turn. Ops:
///
/// - `setMarked text`, `unmark`, `insert text`, `delete n`, `adjust n`: raw
///   `UITextDocumentProxy` calls.
/// - `key text`, `backspace`: the keyboard's own keys (`TypingBridge`), so a
///   held draft is handled as a tap would handle it.
/// - `sample label`: every public proxy reading, and `paths`, key paths read
///   on the proxy through KVC (private state).
/// - `dumpClass [path]`, `dumpIvars depth`, `dumpProtocol text`: the proxy's
///   class (or that of `path` read from it), its ivars, a protocol's methods.
/// - `perform selector` on the proxy, or on `path` read from it;
///   `setValue path n` sets a key path on the proxy to the number `n`.
/// - `draft id raw`: plays the app's part: publishes the transcript as
///   `SessionSnapshot.draft` with the app alive. `written id text`: publishes
///   the written text as a delivery that replaces it. The keyboard's own
///   draft code then types and swaps it.
/// - `idle`: the app's dictations are over (no draft, nothing writing).
/// - `sync method`: asks the host for fresh state (`adjust`, `flag`, `nudge`) and
///   logs what it pushed. `pBegin id text mech`, `pSwap id text`: the swap
///   prototypes (`DraftSwapPrototype`), P (plain draft) or H (marked draft).
///   `pReset` forgets the prototypes' drafts. `dismiss`: the keyboard's
///   dismiss key.
///
/// Every `textWillChange`, `textDidChange`, `selectionWillChange` and
/// `selectionDidChange` is logged with the readings inside it.
@MainActor
final class DraftProbe {
    static let shared = DraftProbe()
    /// Drafts go into every host while the probe runs a dictation, whatever
    /// `Delivery.draftHosts` says.
    static var draftsEverywhere = false

    private weak var controller: UIInputViewController?
    private var key: ((String) -> Void)?
    private var backspace: (() -> Void)?
    private var timer: Timer?
    private var heartbeat: Timer?
    private var running: String?
    private var startedAt = Date()
    private var pathsToRead: [String] = []
    /// Dictation ids the run names, as UUIDs, until the next `pReset`.
    private var ids: [String: UUID] = [:]
    private var destination: FieldIdentity?
    /// Document states the host pushed, counted, and the last one.
    private(set) var pushCount = 0
    private(set) var lastPush: HostState?
    private lazy var prototype = DraftSwapPrototype(
        probe: self, proxy: { [weak self] in self?.controller?.textDocumentProxy }, log: { [weak self] in self?.log($0) })

    private let store = SharedStore.shared
    private let folder: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID)?
        .appendingPathComponent("probe", isDirectory: true)

    func attach(_ controller: UIInputViewController, key: @escaping (String) -> Void, backspace: @escaping () -> Void) {
        self.controller = controller
        self.key = key
        self.backspace = backspace
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        hookStateUpdates(controller)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in DraftProbe.shared.poll() }
        }
        log(["event": "attached", "documentIdentifier": controller.textDocumentProxy.documentIdentifier.uuidString])
    }

    func callback(_ name: String) {
        guard controller != nil else { return }
        var entry = readings()
        entry["event"] = name
        log(entry)
    }

    private var hooked = false

    /// Logs each document state the host pushes to this process
    /// (`_handleInputViewControllerState:`), before the proxy applies it.
    private func hookStateUpdates(_ controller: UIInputViewController) {
        guard !hooked else { return }
        hooked = true
        let proxyClass: AnyClass = type(of: controller.textDocumentProxy as AnyObject)
        for (cls, name) in [(proxyClass, "proxy"), (UIInputViewController.self, "controller")] {
            // Called on the XPC connection's queue, not the main thread.
            let ok = VIQProbeHook(cls, "_handleInputViewControllerState:") { @Sendable argument, fields in
                let arrived = Date()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { DraftProbe.shared.hostState(name, argument, fields, arrived) }
                }
            }
            log(["event": "hook", "on": name, "installed": ok])
        }
        // Every write to the field, the probe's and the keyboard's own, with
        // the keyboard frames that made it.
        VIQProbeHookWrites(proxyClass) { call, argument in
            let frames = Thread.callStackSymbols.dropFirst(3).prefix(8)
                .filter { $0.contains("VoiceIQKeyboard") }
                .map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ") }
            MainActor.assumeIsolated {
                DraftProbe.shared.log(["event": "write", "call": call, "argument": argument, "from": Array(frames.prefix(4))])
            }
        }
    }

    private func hostState(_ receiver: String, _ state: String, _ fields: [String: String], _ arrived: Date) {
        // Only the proxy's class has the method; the controller hook is not installed.
        pushCount += 1
        lastPush = HostState(before: fields["contextBeforeInput"] ?? "", after: fields["contextAfterInput"] ?? "",
                             marked: fields["markedText"], selected: fields["selectedText"],
                             documentID: fields["documentIdentifier"], arrived: arrived)
        var entry = readings()
        entry["fields"] = fields
        entry["arrivedMs"] = Int(arrived.timeIntervalSince(startedAt) * 1000)
        entry["event"] = "hostState"
        entry["receiver"] = receiver
        entry["state"] = state
        log(entry)
    }

    // MARK: - Commands

    private struct Command: Decodable {
        let id: String
        var paths: [String]?
        var sync: String?
        var timeoutMs: Int?
        let steps: [Step]
    }

    private struct Step: Decodable {
        let ops: [Op]
        var thenMs: Int?
    }

    private struct Op: Decodable {
        let op: String
        var text: String?
        var n: Int?
        var label: String?
        var id: String?
        var selector: String?
        var path: String?
        var mech: String?
    }

    private func poll() {
        guard running == nil, let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent("cmd.json")),
              let command = try? JSONDecoder().decode(Command.self, from: data),
              (try? String(contentsOf: folder.appendingPathComponent("done"), encoding: .utf8)) != command.id,
              command.id != lastRun
        else { return }
        running = command.id
        lastRun = command.id
        startedAt = Date()
        pathsToRead = command.paths ?? []
        prototype.method = command.sync.flatMap(DraftSwapPrototype.SyncMethod.init) ?? .nudge
        prototype.timeout = Double(command.timeoutMs ?? 150) / 1000
        log(["event": "start"])
        let steps = command.steps
        Task { @MainActor in await DraftProbe.shared.run(steps, id: command.id) }
    }

    private var lastRun: String?

    /// Each step's ops run in one run-loop turn unless one of them is a
    /// prototype op, which waits for the host's pushes.
    private func run(_ steps: [Step], id: String) async {
        for step in steps {
            for op in step.ops { await perform(op) }
            try? await Task.sleep(nanoseconds: UInt64(step.thenMs ?? 0) * 1_000_000)
        }
        log(["event": "end"])
        running = nil
        try? id.write(to: folder!.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }

    private func perform(_ op: Op) async {
        guard let proxy = controller?.textDocumentProxy else { return log(["event": "noProxy", "op": op.op]) }
        var entry: [String: Any] = ["event": "op", "op": op.op]
        if let text = op.text { entry["text"] = text }
        if let n = op.n { entry["n"] = n }
        switch op.op {
        case "setMarked":
            let text = op.text ?? ""
            proxy.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
        case "unmark": proxy.unmarkText()
        case "insert": proxy.insertText(op.text ?? "")
        case "delete": for _ in 0..<(op.n ?? 1) { proxy.deleteBackward() }
        case "adjust": proxy.adjustTextPosition(byCharacterOffset: op.n ?? 0)
        case "key":
            await prototype.prepareForKey()
            key?(op.text ?? "")
        case "backspace":
            await prototype.prepareForKey()
            for _ in 0..<(op.n ?? 1) { backspace?() }
        case "dismiss": controller?.dismissKeyboard()
        case "sync":
            let state = await prototype.sync(op.label ?? "probe", method: op.text.flatMap(DraftSwapPrototype.SyncMethod.init))
            entry["answered"] = state != nil
        case "pBegin":
            await prototype.begin(op.id ?? "d", raw: op.text ?? "",
                                  mechanism: op.mech.flatMap(DraftSwapPrototype.Mechanism.init) ?? .plain)
        case "pSwap": await prototype.swap(op.id ?? "d", written: op.text ?? "")
        case "pReset":
            // Dictation names live until the next run, across commands.
            prototype.reset()
            ids = [:]
        case "sample":
            entry = readings()
            entry["event"] = "sample"
            entry["label"] = op.label ?? ""
        case "dumpClass":
            let target = op.path.map { VIQProbeValueForKeyPath(proxy as AnyObject, $0) as AnyObject } ?? proxy as AnyObject
            entry["class"] = VIQProbeDescribeClass(type(of: target))
        case "dumpClassNamed":
            entry["class"] = NSClassFromString(op.text ?? "").map { VIQProbeDescribeClass($0) } ?? "<no such class>"
        case "dumpProtocol":
            entry["class"] = VIQProbeDescribeProtocol(op.text ?? "")
        case "place":
            // Everything that might name the field or page, flattened.
            var flat: [String: String] = [:]
            let keys = ["autocapitalizationType", "autocorrectionType", "spellCheckingType", "smartQuotesType",
                        "smartDashesType", "smartInsertDeleteType", "keyboardType", "keyboardAppearance",
                        "returnKeyType", "enablesReturnKeyAutomatically", "secureTextEntry", "textContentType",
                        "passwordRules", "inlinePredictionType", "mathExpressionCompletionType",
                        "writingToolsBehavior", "allowedWritingToolsResultOptions", "conversationContext",
                        "documentInputMode", "hasText", "selectedText"]
            for key in keys {
                flat["public.\(key)"] = VIQProbeValueForKeyPath(proxy as AnyObject, key).map { String(describing: $0) } ?? "nil"
            }
            if let controller {
                for key in ["primaryLanguage", "hasFullAccess", "needsInputModeSwitchKey", "hasDictationKey",
                            "textInputMode.primaryLanguage", "_hostBundleID", "_hostPID", "_hostApplicationBundleIdentifier"] {
                    flat["controllerKVC.\(key)"] = VIQProbeValueForKeyPath(controller, key).map { String(describing: $0) } ?? "nil"
                }
                flat.merge(VIQProbeFlatten(controller, op.n ?? 3, "controller")) { a, _ in a }
            }
            flat.merge(VIQProbeFlatten(proxy as AnyObject, 7, "proxy")) { a, _ in a }
            flat.merge(VIQProbeFlatten(VIQProbeLastState(), 7, "lastPushedState")) { a, _ in a }
            entry["flat"] = flat
        case "dumpIvars":
            entry["ivars"] = VIQProbeDescribeIvars(proxy as AnyObject, op.n ?? 1)
        case "perform":
            var target: AnyObject = proxy as AnyObject
            if let path = op.path { target = VIQProbeValueForKeyPath(target, path) as AnyObject }
            entry["result"] = VIQProbePerform(target, op.selector ?? "").map { String(describing: $0) } ?? "<does not respond>"
            entry["selector"] = op.selector ?? ""
        case "setValue":
            entry["result"] = VIQProbeSetValue(proxy as AnyObject, op.path ?? "", op.n.map { NSNumber(value: $0) }) ?? "ok"
            entry["path"] = op.path ?? ""
        case "draft": publishDraft(op.id ?? "d", raw: op.text ?? "", proxy: proxy)
        case "written": publishWritten(op.id ?? "d", text: op.text ?? "")
        case "idle": publishIdle()
        default: entry["error"] = "unknown op"
        }
        if op.op != "sample" { entry["label"] = op.label ?? "" }
        log(entry)
    }

    // MARK: - The app's part

    private func uuid(_ name: String) -> UUID {
        if let known = ids[name] { return known }
        let made = UUID()
        ids[name] = made
        return made
    }

    private func keepAppAlive() {
        store.heartbeat = Date()
        guard heartbeat == nil else { return }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            Task { @MainActor in SharedStore.shared.heartbeat = Date() }
        }
    }

    private func publishDraft(_ name: String, raw: String, proxy: UITextDocumentProxy) {
        Self.draftsEverywhere = true
        keepAppAlive()
        let field = FieldIdentity(hostBundleID: nil, documentID: proxy.documentIdentifier)
        destination = field
        var snapshot = store.snapshot
        snapshot.phase = .processing
        snapshot.field = field
        snapshot.draft = Delivery(id: uuid(name), text: raw, destination: field, stoppedAt: Date())
        snapshot.writingDrafts = Array(Set((snapshot.writingDrafts ?? []) + [uuid(name)]))
        store.publish(snapshot)
        DarwinNotifier.post(.state)
    }

    private func publishWritten(_ name: String, text: String) {
        keepAppAlive()
        var snapshot = store.snapshot
        snapshot.writingDrafts = (snapshot.writingDrafts ?? []).filter { $0 != uuid(name) }
        snapshot.delivery = Delivery(text: text, destination: destination, stoppedAt: Date(), replacesDraft: uuid(name))
        store.publish(snapshot)
        DarwinNotifier.post(.state)
    }

    private func publishIdle() {
        var snapshot = store.snapshot
        snapshot.phase = .warm
        snapshot.draft = nil
        snapshot.writingDrafts = []
        store.publish(snapshot)
        DarwinNotifier.post(.state)
    }

    // MARK: - Readings

    private func readings() -> [String: Any] {
        guard let proxy = controller?.textDocumentProxy else { return ["proxy": "none"] }
        var entry: [String: Any] = [
            "before": proxy.documentContextBeforeInput as Any? ?? NSNull(),
            "after": proxy.documentContextAfterInput as Any? ?? NSNull(),
            "selectedText": proxy.selectedText as Any? ?? NSNull(),
            "hasText": proxy.hasText,
            "documentIdentifier": proxy.documentIdentifier.uuidString,
            "keyboardType": proxy.keyboardType.map { $0.rawValue } as Any? ?? NSNull(),
            "returnKeyType": proxy.returnKeyType.map { $0.rawValue } as Any? ?? NSNull(),
            "isSecureTextEntry": proxy.isSecureTextEntry.map { $0 } as Any? ?? NSNull(),
            "textContentType": (proxy.textContentType ?? nil).map { $0.rawValue } as Any? ?? NSNull(),
            "deliveryHandled": store.insertedDeliveryID?.uuidString as Any? ?? NSNull(),
        ]
        var state: [String: String] = [:]
        for path in pathsToRead {
            state[path] = VIQProbeValueForKeyPath(proxy as AnyObject, path).map { String(describing: $0) } ?? "nil"
        }
        if !state.isEmpty { entry["private"] = state }
        return entry
    }

    private func log(_ entry: [String: Any]) {
        guard let folder else { return }
        var line = entry
        line["ms"] = Int(Date().timeIntervalSince(startedAt) * 1000)
        line["at"] = Date().timeIntervalSince1970
        line["cmd"] = running ?? ""
        guard JSONSerialization.isValidJSONObject(line),
              var data = try? JSONSerialization.data(withJSONObject: line) else { return }
        data.append(0x0A)
        let url = folder.appendingPathComponent("log.jsonl")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
#endif
