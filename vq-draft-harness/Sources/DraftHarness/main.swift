// Draft harness: drives FieldDraft (the real Mac draft code) against an
// NSTextView in this process, with the real DraftOverlay, and screenshots
// each stage. Usage: swift run -c debug DraftHarness <outdir>
import AppKit
import SwiftUI
@testable import VoiceIQCore
import VoiceIQBridge

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/draft-harness")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

@MainActor func log(_ s: String) { print(s); fflush(stdout) }

@MainActor func shot(_ name: String, _ window: NSWindow) {
    // Window plus margin, so the overlay panels (separate windows) are in it.
    let f = window.frame.insetBy(dx: -40, dy: -40)
    let primary = NSScreen.screens[0].frame.height
    let rect = "\(Int(f.minX)),\(Int(primary - f.maxY)),\(Int(f.width)),\(Int(f.height))"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-R", rect, out.appendingPathComponent("\(name).png").path]
    try? p.run(); p.waitUntilExit()
}

@MainActor final class Harness {
    let window = NSWindow(contentRect: NSRect(x: 300, y: 400, width: 640, height: 260),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 200))
    let pill = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 640, height: 80),
                        styleMask: [.borderless], backing: .buffered, defer: false)

    func setUp() {
        text.font = .systemFont(ofSize: 18)
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        window.contentView = text
        window.title = "Draft harness"
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        pill.contentView = NSHostingView(rootView: HStack(spacing: 28) {
            VStack { WaveformView(level: .silent, processing: false); Text("listening").font(.caption) }
            VStack { WaveformView(processing: true); Text("transcribing").font(.caption) }
            VStack { WaveformView(processing: true, writing: true); Text("writing").font(.caption) }
        }.padding(10).background(Color.white))
        pill.orderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reset(_ value: String, caret: Int) {
        text.string = value
        text.setSelectedRange(NSRange(location: caret, length: 0))
        window.makeFirstResponder(text)
    }

    func context() -> DictationContext {
        let capture = FocusedFieldCapture()
        capture.set(AXInserter.focusedTextField(pid: getpid()), surroundingText: nil)
        return DictationContext(targetAppBundleID: nil, targetAppName: "Harness", targetPID: getpid(), focusedField: capture)
    }

    func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// One scenario: start, show `heard`, run `meanwhile`, replace with `written`.
    func scenario(_ name: String, start: String, caret: Int, heard: String, written: String,
                  meanwhile: () -> Void = {}) async {
        reset(start, caret: caret)
        await pause(0.4)
        let overlay = DraftOverlay()
        guard let draft = FieldDraft.begin(context: context(), inserter: InsertionCoordinator(), marks: overlay) else {
            log("[\(name)] begin: nil (field not draftable)"); return
        }
        await pause(0.6); shot("\(name)-1-spinner", window)
        if name == "plain" { windows("plain spinner") }
        let shown = await draft.show(heard)
        log("[\(name)] show: \(shown) field=\(text.string.debugDescription)")
        await pause(0.5); shot("\(name)-2-draft", window)
        if name == "plain" { windows("plain draft shown"); let el = AXInserter.focusedTextField(pid: getpid())!; let ns = text.string as NSString; let loc = ns.range(of: " Um").location; log("[plain] draft range loc=\(loc) len=\(ns.length - loc) bounds(AppKit)=\(String(describing: FieldDraft.bounds(in: el, location: loc, length: ns.length - loc))) lineRects=\(FieldDraft.lineRects(in: el, location: loc, length: ns.length - loc)) firstRectForRange(screen)=\(text.firstRect(forCharacterRange: NSRange(location: loc, length: ns.length - loc), actualRange: nil))"); log("[plain] text view window frame=\(window.frame) caret rect(AppKit)=\(String(describing: FieldDraft.caretRect(in: AXInserter.focusedTextField(pid: getpid())!, at: (text.string as NSString).length, of: text.string)))") }
        meanwhile()
        await pause(0.4)
        let replaced = await draft.replace(with: written)
        draft.end()
        let sel = text.selectedRange()
        log("[\(name)] replace: \(replaced) field=\(text.string.debugDescription) selection=\(sel.location),\(sel.length)")
        await pause(0.3); shot("\(name)-3-final", window)
    }

    func run() async {
        log("AX trusted: \(AXIsProcessTrusted())")
        if ProcessInfo.processInfo.environment["DEVICES_ONLY"] != nil { await devices(); log("done"); NSApp.terminate(nil); return }
        await pause(1.0)
        shot("pill-waveforms", pill)
        await scenario("plain", start: "Hello there.", caret: 12,
                       heard: "um so see you at three tomorrow", written: "See you at 3 tomorrow.")
        await scenario("multiline", start: "Notes:\n", caret: 7,
                       heard: "first we ship the draft feature then we test it on the mac mini and after that on the phone with the keyboard and then we write the activity log for it",
                       written: "First, we ship the draft feature. Then we test it on the Mac mini, then on the phone with the keyboard. Then we write its activity log.")
        await scenario("typed-before", start: "Hello there.", caret: 12,
                       heard: "see you at three", written: "See you at 3.") { [text] in
            text.insertText("Hi! ", replacementRange: NSRange(location: 0, length: 0))
        }
        await scenario("caret-moved", start: "Hello there.", caret: 12,
                       heard: "see you at three", written: "See you at 3.") { [text] in
            text.setSelectedRange(NSRange(location: 2, length: 0))
        }
        await scenario("edited-draft", start: "Hello there.", caret: 12,
                       heard: "see you at three", written: "See you at 3.") { [text] in
            let r = (text.string as NSString).range(of: "three")
            text.insertText("four", replacementRange: r)
        }
        await scenario("deleted-draft", start: "Hello there.", caret: 12,
                       heard: "see you at three", written: "See you at 3.") { [text] in
            text.string = "Hello there."
        }
        // Two dictations in one field: B spoken while A's writer runs, B's
        // writer first, text typed between them.
        reset("Earlier dictation, already written.", caret: 35)
        await pause(0.4)
        let ctx = context()
        if let first = FieldDraft.begin(context: ctx, inserter: InsertionCoordinator(), marks: DraftOverlay()) {
            log("[overlap] A show: \(await first.show("um first one"))")
            text.insertText(" (typed)", replacementRange: text.selectedRange())
            await pause(0.3)
            if let second = FieldDraft.begin(context: ctx, inserter: InsertionCoordinator(), marks: DraftOverlay()) {
                log("[overlap] B show: \(await second.show("second one"))")
                await pause(0.5); shot("overlap-1-two-drafts", window)
                log("[overlap] B replace: \(await second.replace(with: "Second one.")) field=\(text.string.debugDescription)")
                second.end()
            } else { log("[overlap] B begin: nil") }
            await pause(0.3); shot("overlap-2-second-written", window)
            log("[overlap] A replace: \(await first.replace(with: "First one.")) field=\(text.string.debugDescription)")
            first.end()
            await pause(0.3); shot("overlap-3-both-written", window)
        } else { log("[overlap] A begin: nil") }
        await devices()
        log("done")
        NSApp.terminate(nil)
    }

    func windows(_ label: String) {
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        log("[windows] \(label): \(mine.count) windows owned by pid \(getpid())")
        for w in mine {
            log("   id=\(w[kCGWindowNumber as String] ?? "?") layer=\(w[kCGWindowLayer as String] ?? "?") onscreen=\(w[kCGWindowIsOnscreen as String] ?? "nil") alpha=\(w[kCGWindowAlpha as String] ?? "?") bounds(top-left)=\(w[kCGWindowBounds as String] ?? "?") name=\(w[kCGWindowName as String] ?? "")")
        }
    }

    func axValue(_ e: AXUIElement?) -> String {
        guard let e else { return "<no element>" }
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXValueAttribute as CFString, &v)
        return (v as? String).debugDescription
    }


    func screen(_ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", out.appendingPathComponent("\(name).png").path]
        try? p.run(); p.waitUntilExit()
    }

    func sh(_ path: String, _ args: [String]) -> String {
        let p = Process(); let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe
        try? p.run(); p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func osa(_ script: String) -> String { sh("/usr/bin/osascript", ["-e", script]) }

    func readField(_ pid: pid_t) -> String {
        guard let f = AXInserter.focusedTextField(pid: pid), let r = PasteCheck.reading(of: f) else { return "<unreadable>" }
        return "value=\(r.value.debugDescription) caret=\(r.caret) sel=\(r.selectionLength)"
    }

    func typeKeys(_ s: String) async {
        let src = CGEventSource(stateID: .hidSystemState)
        for ch in s.utf16 {
            var c = ch
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                e?.post(tap: .cghidEventTap)
            }
            await pause(0.08)
        }
    }

    func click(_ x: Double, _ y: Double) {
        let pt = CGPoint(x: x, y: y)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    func openPage(_ appName: String) {
        let html = "<textarea id=t autofocus style='width:600px;height:150px;font-size:18px'>Hello there.</textarea><script>const t=document.getElementById('t');t.focus();t.setSelectionRange(12,12)</script>"
        let url = "data:text/html," + html.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        _ = sh("/usr/bin/open", ["-a", appName, url])
    }

    enum Action { case swap, typeThenSwap(String), esc, focusAway }

    /// One dictation in another app's focused field, through the real
    /// DraftStage + FieldDraft: spinner, draft, then the action.
    func external(_ name: String, bundleID: String, action: Action, setUp: () async -> Void) async {
        log("---- [\(name)]")
        await setUp()
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            log("[\(name)] app not running"); return
        }
        let pid = app.processIdentifier
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
        app.activate()
        await pause(3.0)
        log("[\(name)] frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")")
        log("[\(name)] before: \(readField(pid))")
        let capture = FocusedFieldCapture()
        capture.set(AXInserter.focusedTextField(pid: pid), surroundingText: nil)
        let ctx = DictationContext(targetAppBundleID: bundleID, targetAppName: name, targetPID: pid, focusedField: capture)
        guard let draft = FieldDraft.begin(context: ctx, inserter: InsertionCoordinator(), marks: DraftOverlay()) else {
            log("[\(name)] begin: nil"); return
        }
        await pause(0.6); screen("\(name)-1-spinner")
        var kept = 0
        let obs = NotificationCenter.default.addObserver(forName: .voiceIQDraftKept, object: nil, queue: nil) { _ in kept += 1 }
        defer { NotificationCenter.default.removeObserver(obs) }
        let stage = DraftStage(draft: draft, turn: nil) {}
        stage.show("see you at three")
        let shown = await stage.shown()
        log("[\(name)] show: \(shown) \(readField(pid))")
        await pause(0.6); screen("\(name)-2-draft")
        switch action {
        case .swap:
            let r = await draft.replace(with: "See you at 3.")
            log("[\(name)] replace: \(r) \(readField(pid))")
        case .typeThenSwap(let keys):
            await typeKeys(keys)
            await pause(0.4)
            log("[\(name)] typed \(keys.debugDescription) while writer runs: \(readField(pid))")
            screen("\(name)-3-typed")
            let r = await draft.replace(with: "See you at 3.")
            await pause(0.3)
            log("[\(name)] replace: \(r) \(readField(pid))")
        case .esc:
            await stage.withdraw()
            await pause(0.3)
            log("[\(name)] withdraw (Esc): \(readField(pid)) draftKeptNotifications=\(kept)")
        case .focusAway:
            click(760 + 300, 120 + 180)
            await pause(0.8)
            log("[\(name)] clicked into the other document; focused now: \(readField(pid))")
            let r = await draft.replace(with: "See you at 3.")
            await pause(0.3)
            log("[\(name)] replace: \(r) focused: \(readField(pid))")
            log("[\(name)] files on disk after autosave: main=\((try? String(contentsOf: out.appendingPathComponent("te/vqh-\(teCount).txt"), encoding: .utf8)).debugDescription)")
        }
        stage.end()
        await pause(0.4); screen("\(name)-4-final")
    }

    func teWindows() -> [AXUIElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first else { return [] }
        var ws: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &ws)
        return (ws as? [AXUIElement]) ?? []
    }
    func title(_ w: AXUIElement) -> String { var t: CFTypeRef?; AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t); return t as? String ?? "" }
    func place(_ w: AXUIElement, _ x: Double, _ y: Double) {
        var pt = CGPoint(x: x, y: y); var sz = CGSize(width: 600, height: 300)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &pt)!)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &sz)!)
    }
    func closeMine() {
        for w in teWindows() where title(w).hasPrefix("vqh-") {
            var btn: CFTypeRef?
            if AXUIElementCopyAttributeValue(w, kAXCloseButtonAttribute as CFString, &btn) == .success, let btn {
                AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString)
            }
        }
    }
    var teCount = 0
    func textEdit(second: Bool = false) async {
        closeMine(); await pause(0.8)
        teCount += 1
        let dir = out.appendingPathComponent("te"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let main = dir.appendingPathComponent("vqh-\(teCount).txt"); try? "Hello there.".write(to: main, atomically: true, encoding: .utf8)
        if second {
            let other = dir.appendingPathComponent("vqh-other-\(teCount).txt"); try? "Other field.".write(to: other, atomically: true, encoding: .utf8)
            _ = sh("/usr/bin/open", ["-a", "TextEdit", other.path]); await pause(2.5)
            if let w = teWindows().first(where: { title($0).hasPrefix("vqh-other") }) { place(w, 760, 120) }
        }
        _ = sh("/usr/bin/open", ["-a", "TextEdit", main.path]); await pause(2.5)
        if let w = teWindows().first(where: { title($0) == main.lastPathComponent }) { place(w, 100, 120) }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first {
            app.activate(); await pause(0.8)
            if let f = AXInserter.focusedTextField(pid: app.processIdentifier) {
                var range = CFRange(location: 12, length: 0)
                AXUIElementSetAttributeValue(f, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &range)!)
            }
        }
    }

    func devices() async {
        await external("safari-swap", bundleID: "com.apple.Safari", action: .swap) { openPage("Safari"); await pause(7) }
        await external("chrome-swap", bundleID: "com.google.Chrome", action: .swap) { openPage("Google Chrome"); await pause(7) }
        await external("chrome-type", bundleID: "com.google.Chrome", action: .typeThenSwap(" ok")) { openPage("Google Chrome"); await pause(7) }
        await external("chrome-esc", bundleID: "com.google.Chrome", action: .esc) { openPage("Google Chrome"); await pause(7) }
        await external("textedit-swap", bundleID: "com.apple.TextEdit", action: .swap) { await textEdit() }
        await external("textedit-type", bundleID: "com.apple.TextEdit", action: .typeThenSwap(" ok")) { await textEdit() }
        await external("textedit-esc", bundleID: "com.apple.TextEdit", action: .esc) { await textEdit() }
        await external("textedit-focus-away", bundleID: "com.apple.TextEdit", action: .focusAway) { await textEdit(second: true) }
        closeMine()
    }

    func safariShot(_ name: String, _ pid: pid_t) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", out.appendingPathComponent("\(name).png").path]
        try? p.run(); p.waitUntilExit()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let harness = MainActor.assumeIsolated { Harness() }
MainActor.assumeIsolated {
    harness.setUp()
    Task { @MainActor in await harness.run() }
}
app.run()
