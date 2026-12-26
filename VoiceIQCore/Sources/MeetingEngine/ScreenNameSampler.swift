#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import os
import ScreenCaptureKit
import Vision

/// Reads name tags off the screen every few seconds while a meeting records:
/// a snapshot read with on-device text recognition, plus the call app's
/// window text through the Accessibility API (`CallWindowText`).
///
/// Each snapshot is read and dropped at once; it is never written to disk or
/// sent anywhere. Only the name-like text and its time are kept, for
/// `ScreenSpeakerNames` to match against the speakers once the transcript exists.
public final class ScreenNameSampler: @unchecked Sendable {
    static let interval: Duration = .seconds(3)
    /// Longest snapshot side read, in pixels. Name tags stay legible and a 5K
    /// display does not cost four times as much.
    static let maxPixels: CGFloat = 2560

    private let startedAt = Date()
    private let hostStart = MeetingClock.now
    var clock = MeetingClock(start: MeetingClock.now)
    private var bundleID: String?
    /// `bundleID` is a chat app picked as the frontmost call app, which may
    /// just be open beside the call: picked again on every tick.
    private var pickedChat = false
    private var pid: pid_t?
    /// `pid` was picked for showing a joined call room, not only a call
    /// site's page; until then it is picked again on every tick.
    private var pidHoldsRoom = false
    private var tick = 0
    private var chromium: (pid: pid_t, isChromium: Bool)?
    /// Stop reads this from outside the sampling task. A busy browser can
    /// still need retries after a different process takes over the call.
    private let pulses = OSAllocatedUnfairLock(initialState: (stopped: false, tries: [pid_t: Int]()))
    var pendingPulses: Set<pid_t> { pulses.withLock { Set($0.tries.keys) } }
    private var lastPulse: pid_t?
    /// A Chromium browser's page text is read on every this-many ticks (15 s),
    /// since each read briefly makes the browser animate its window moves.
    static let browserTreeEvery = 5
    /// In a joined Google Meet room the page's tree stays open for the whole
    /// recording. A tick starts 1 s after the last one ended (about every
    /// 2 s, MEASURED 2026-12-03 on the Mac mini) and reads who the page marks
    /// as speaking (`SpeakingTiles`): reads `burstGaps` apart. The gaps are
    /// uneven, so a mark cycling on a fixed period cannot look still:
    /// MEASURED 2026-12-03 on the Mac mini, the mock's 3 classes every 100 ms
    /// (a 300 ms cycle) read 4 times 250 ms apart, about 262 ms with the
    /// reads, showed a speaker on 7 of some 45 speaking ticks, as a simulation
    /// of that aliasing predicts (10 to 24 %). The tiles are found again
    /// every `browserTreeEvery` ticks and whenever a tag stops showing its
    /// name, and the snapshot is read every `snapshotEvery` ticks. Switched
    /// off at Stop, when the room closes, when the call moves to another
    /// process, and for good when reads keep running slow.
    static let speakingInterval: Duration = .seconds(1)
    static let burstGaps: [Duration] = [130, 170, 110, 190, 150].map { .milliseconds($0) }
    static let snapshotEvery = 3
    /// A burst whose reads take longer than this, on `slowLimit` ticks in a
    /// row, ends the hold for the rest of the recording: the page is too big
    /// to read every second without slowing Chrome.
    static let slowBurst: TimeInterval = 0.6
    static let slowLimit = 3
    /// The Meet room whose tree is held open, and its tiles as last found.
    private var holding: (pid: pid_t, tiles: [String: CallWindowText.MeetTile])?
    private var slowBursts = 0, slowWalks = 0
    private var holdingTooSlow = false
    /// With no source: the apps the call being joined runs in, besides a
    /// browser. Nil reads any call app.
    private let joining: Set<String>?
    private var snapshots = false
    /// A chat site's page may be the call's window: the call was detected on
    /// one, or not detected at all (Fable on #146).
    private let chats: Bool
    private let samples = OSAllocatedUnfairLock(initialState: [ScreenNameSample]())
    private var task: Task<Void, Never>?

    /// `source` is the call app or browser, when one was detected. With none,
    /// the frontmost known call app is read, or with `joining` (Join and
    /// Record) the frontmost of those apps or a browser meeting tab, so
    /// another call app left open is not read; with none of them, nothing is.
    public init(source: CallSource?, joining: Set<String>? = nil) {
        switch source {
        case let .app(bundleID, _): self.bundleID = bundleID; chats = false
        case let .browser(bundleID, host): self.bundleID = bundleID; chats = CallApps.isChat(host: host)
        // Join and Record joins Zoom, Meet, Teams or Webex, never a chat site.
        case nil: bundleID = nil; chats = joining == nil
        }
        self.joining = joining
    }

    public func start() {
        // A meeting never raises a permission prompt; the dictation onboarding
        // asks for Screen Recording and Accessibility. Either one is enough.
        snapshots = CGPreflightScreenCaptureAccess()
        let accessibility = AXIsProcessTrusted()
        if accessibility { Self.endLeftoverPulse() }
        guard snapshots || accessibility else {
            Log.meeting.info("screen names off: no Screen Recording or Accessibility access")
            return
        }
        task = Task.detached(priority: .utility) { [weak self] in
            await withTaskGroup(of: Void.self) { cleanup in
                while !Task.isCancelled, let self {
                    if self.clock.snapshot.pausedAt != nil {
                        try? await Task.sleep(for: .seconds(1))
                        continue
                    }
                    // Join and Record can start before a call window exists.
                    let resolved = await self.resolveCallApp(accessibility: accessibility)
                    // A busy old browser must not delay Meet's speaking bursts.
                    // Join its cleanup before another browser can be claimed.
                    if let held = self.holding?.pid {
                        if cleanup.isEmpty, self.pendingPulses.count > 1 {
                            cleanup.addTask {
                                for attempt in 0..<3 {
                                    if attempt > 0 { try? await Task.sleep(for: Self.speakingInterval) }
                                    guard !Task.isCancelled, self.pendingPulses.count > 1 else { return }
                                    self.retryPulses(except: held)
                                }
                            }
                        }
                    } else {
                        await cleanup.waitForAll()
                        self.retryPulses(except: nil)
                    }
                    if resolved, !Task.isCancelled { await self.sample() }
                    try? await Task.sleep(for: self.holding == nil ? Self.interval : Self.speakingInterval)
                }
            }
        }
    }

    /// Whether there is a call app to read. A recording started by hand, with
    /// no call detected (a call app without microphone access, or one just
    /// being opened), reads the frontmost call app once there is one.
    private func resolveCallApp(accessibility: Bool) async -> Bool {
        if bundleID == nil || pickedChat, let front = Self.frontCallApp(among: joining), front != bundleID {
            // The next tick reads the new app's page at once.
            await letGo(); bundleID = front; pid = nil; pidHoldsRoom = false; tick = 0
            pickedChat = CallApps.voiceNoteApps.contains(front)
        }
        guard let bundleID else { return false }
        // A call app relaunched mid-call is a new process (Codex on #146).
        if let held = pid, NSRunningApplication(processIdentifier: held)?.isTerminated != false { await letGo(); pid = nil; pidHoldsRoom = false }
        if !pidHoldsRoom, accessibility, let found = Self.callPID(bundleID: bundleID, chats: chats) {
            // Another instance (a second Chrome profile) took the call: the
            // first one's tree is switched off before the new one is read.
            if pid != found.pid { await letGo(); tick = 0 }
            pid = found.pid; pidHoldsRoom = found.joined
            AccessibilityWaker.wakeIfNeeded(bundleID: bundleID, pid: found.pid)
        }
        return snapshots || pid != nil
    }

    /// The process that holds the call. A browser can run several instances
    /// under one bundle ID (separate profiles, the live-call probe's four
    /// Chromes), and Core Audio's tap takes all of them, so the call is the
    /// one showing a joined call room, the frontmost such, not whichever
    /// instance the system lists first. A call site's page alone (a Teams or
    /// WhatsApp chat) counts only when no instance shows a joined room, since
    /// not every site's room address is known (Codex on #146).
    /// A browser's installed web apps (Google Meet's, say) run as processes
    /// of their own and show their windows from them (`CallDetector.webAppPIDs`),
    /// so they are instances too.
    /// `joined`: the pick is final, an app's only instance (not a browser's)
    /// or one showing a joined room.
    static func callPID(bundleID: String, chats: Bool) -> (pid: pid_t, joined: Bool)? {
        let running = NSWorkspace.shared.runningApplications
        let instances = running.filter { $0.bundleIdentifier == bundleID }.map(\.processIdentifier)
        guard CallApps.browsers.contains(bundleID) else { return instances.first.map { ($0, true) } }
        let webApps = CallDetector.webAppPIDs(of: bundleID, in: running.compactMap { app in
            app.bundleIdentifier.map { (bundleID: $0, pid: app.processIdentifier) }
        })
        // Even one process is checked: a browser left alone after its web
        // app quit is no final pick, so the call is found again once the web
        // app reopens (CodeRabbit on #307).
        let pids = instances + webApps
        let windows = Dictionary(pids.map { ($0, CallWindowText.callWindowFrames(pid: $0, chats: chats)) }, uniquingKeysWith: { first, _ in first })
        let joined = Set(pids.filter { windows[$0]?.joined.isEmpty == false })
        let rooms = joined.isEmpty ? Set(pids.filter { windows[$0]?.pages.isEmpty == false }) : joined
        // One browser whose windows, and web apps' (an installed Gmail), show
        // no call: the browser, picked again on each tick in case the call
        // opens in a web app later.
        guard !rooms.isEmpty else { return instances.count == 1 ? (instances[0], false) : nil }
        // Front to back, as `frontCallApp` reads them.
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = onScreen.lazy.filter { $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }.first(where: rooms.contains)
        return (front ?? rooms.min()).map { ($0, !joined.isEmpty) }
    }

    /// The known call app, or the browser showing a meeting page (Google Meet
    /// opened by Join and Record, say), with the frontmost normal window.
    /// `apps` limits the call apps; browsers always count. A chat app
    /// (Messages, WhatsApp) counts only when no meeting is on screen: on
    /// 2026-12-03 a Messages window in front of the Meet window was read for
    /// a whole recording.
    static func frontCallApp(among apps: Set<String>? = nil) -> String? {
        var chat: String?
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var browsersRead = Set<pid_t>()
        for window in windows where window[kCGWindowLayer as String] as? Int == 0 {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { continue }
            // A browser's installed web app's window is the browser's.
            let id = webAppBrowser(owner) ?? owner
            if CallApps.known[id] != nil, apps?.contains(id) ?? true {
                // Behind a chat app's window, another call app's window counts
                // only when its title shows a meeting ("Zoom Meeting"): an idle
                // Zoom or Slack window is not the call a WhatsApp window shows.
                let title = window[kCGWindowName as String] as? String
                if CallApps.voiceNoteApps.contains(id) { chat = chat ?? id; continue }
                // Without Screen Recording there is no title, and the chat
                // app keeps the pick (Neon on #239); it is picked again on
                // each tick, so the call app wins once it is in front.
                if chat == nil || title.map({ title in CallApps.meetingPages.contains { CallApps.shows(title, page: $0) } }) ?? false { return id }
                continue
            }
            guard CallApps.browsers.contains(id) else { continue }
            let title = window[kCGWindowName as String] as? String
            if let title, CallApps.meetingPages.contains(where: { CallApps.shows(title, page: $0) }) { return id }
            // Window titles need Screen Recording; without it, Accessibility
            // reads the browser's pages, once per process. So it does for a web
            // app, whose window title is its name ("Google Meet"), and for an
            // empty title (Neon on #307).
            if title?.isEmpty != false || owner != id, AXIsProcessTrusted(), browsersRead.insert(pid).inserted,
               BrowserPages.read(pid: pid).meeting != nil {
                return id
            }
        }
        return chat
    }

    /// Everything read so far, in time order.
    public func stop() -> [ScreenNameSample] {
        task?.cancel(); task = nil
        // A claim either precedes this snapshot or is refused. Never hold
        // the lock across an Accessibility call.
        let pending = pulses.withLock { state in
            state.stopped = true
            return Set(state.tries.keys)
        }
        // Off the caller's thread: each AX call can wait up to 1 s on a busy
        // Chrome, which can also fail to answer while it builds the tree.
        for pid in pending { _ = Self.shutdownPulse(pid, switchOff: Self.switchOff) }
        let out = samples.withLock { $0 }
        Log.meeting.info("screen names: \(out.count, privacy: .public) snapshots, \(out.filter { !$0.names.isEmpty }.count, privacy: .public) with names")
        return out
    }

    // A snapshot, tree walk or speaking burst that crosses a break is not
    // evidence about either side of it. Only the serial sampling task uses this.
    private var sampleStart: Double = 0

    func beginSample(at hostTime: Double) -> TimeInterval? {
        sampleStart = hostTime
        guard clock.snapshot.pausedAt == nil else { return nil }
        return Date().timeIntervalSince(startedAt)
    }

    private func sample() async {
        guard let time = beginSample(at: MeetingClock.now) else { return }
        // A snapshot that fails costs this tick its image, never the tick:
        // the tick count drives the page reads and the speaking reader.
        var image: CGImage?
        if snapshots && (holding == nil || tick % Self.snapshotEvery == 0) {
            do { image = try await capture() } catch is CancellationError {} catch {
                Log.meeting.notice("screen names snapshot failed: \(String(describing: error), privacy: .public)")
            }
        }
        // Stopped during the capture: no Accessibility reads after Stop (Neon on #239).
        guard !Task.isCancelled else { return }
        var lines = image.flatMap { try? Self.read($0) } ?? []
        // A tick that looked at nothing records nothing: an empty sample
        // counts against every name's share, and a Chromium page read only
        // every fifth tick would otherwise cap a name at 20 %, under
        // `match`'s 50 % (Codex on #146).
        var looked = image != nil
        guard !Task.isCancelled else { return }
        if let pid {
            let browser = bundleID.map(CallApps.browsers.contains) ?? false
            if chromium?.pid != pid { chromium = (pid, Self.isChromium(pid)) }
            if holding?.pid == pid {
                if looked { record(lines, at: time) }
                tick += 1
                let marks: Marks
                if tick % Self.browserTreeEvery == 0, let ended = refind(pid) { marks = ended } else { marks = await readSpeaking(pid) }
                let took = Date().timeIntervalSince(startedAt) - time
                switch marks {
                case let .marked(speaking, at):
                    // The tile names are the page's names: no second walk of the tree.
                    if !Task.isCancelled { record(holding.map { Array($0.tiles.keys) } ?? [], at: at, speaking: speaking) }
                    Log.meeting.notice("screen names tick \(self.tick) at \(String(format: "%.1f", time), privacy: .public) s took \(String(format: "%.2f", took), privacy: .public) s, speaking \(speaking.count, privacy: .public) of \(self.holding?.tiles.count ?? 0, privacy: .public)")
                case .unread:
                    Log.meeting.notice("screen names tick \(self.tick) at \(String(format: "%.1f", time), privacy: .public) s took \(String(format: "%.2f", took), privacy: .public) s, tiles moved")
                case .gone:
                    // The room closed, or reads ran too slow: the tree
                    // goes back to closed, and pulses resume from the
                    // next pulse tick, not this one.
                    await letGo()
                    // Off a pulse tick, so the tree is not opened again at
                    // once; a hold that ended on any other tick is already
                    // off one (Neon on #239).
                    if tick % Self.browserTreeEvery == 0 { tick += 1 }
                    Log.meeting.info("screen names: stopped reading Meet's speaking marks\(self.holdingTooSlow ? " (reads too slow)" : "", privacy: .public)")
                }
                return
            }
            let ours = pendingPulses.contains(pid)
            if browser, chromium?.isChromium == true, ours || Self.webTreeIsOpen(pid) == false {
                if tick % Self.browserTreeEvery == 0 {
                    // The snapshot first, so samples stay in time order.
                    if looked { record(lines, at: time); looked = false }
                    guard claimPulse(pid) else { return }
                    // A Meet room's text and tiles come from one walk.
                    let read: CallWindowText.MeetPage? = if await Self.openWebTree(pid) {
                        CallWindowText.meetPage(pid: pid) ?? .init(lines: CallWindowText.lines(pid: pid, browser: true, chats: chats), tiles: [:])
                    } else { nil }
                    let page = read?.lines ?? []
                    // Its own sample, stamped when it was read (before a
                    // switch-off that can wait 2 s), about 3 s after the
                    // snapshot: `match` pairs by time (agy on #146).
                    let readAt = Date().timeIntervalSince(startedAt)
                    if !Task.isCancelled, !holdingTooSlow,
                       let tiles = read?.tiles, !tiles.isEmpty {
                        // A joined Meet room: the tree stays open from here on.
                        holding = (pid, tiles); slowWalks = 0
                        Log.meeting.info("screen names: reading Meet's speaking marks, \(tiles.count, privacy: .public) tiles")
                    } else if await Self.finishPulse(pid) { forgetPulse(pid) }
                    if !Task.isCancelled { record(page, at: readAt) }
                }
                // Page text counts only at the time it was read: carried to
                // later ticks, an active-speaker tile's old name lands on the
                // next speaker's turn, and `match` pairs names with voices by
                // time (Codex on #146). A name only the page shows (not a
                // tile) therefore has a lower share when snapshots also run.
            } else {
                lines += CallWindowText.lines(pid: pid, browser: browser, chats: chats)
                looked = true
            }
        }
        tick += 1
        if looked { record(lines, at: time) }
        // Each tick's cost, so a slow cadence shows its cause (2026-11-28:
        // 18 samples in 255 s, ticks meant to be 3 s apart).
        let took = Date().timeIntervalSince(startedAt) - time
        Log.meeting.notice("screen names tick \(tick) at \(String(format: "%.1f", time), privacy: .public) s took \(String(format: "%.2f", took), privacy: .public) s, \(looked ? "sample" : "nothing", privacy: .public)")
    }

    func record(_ lines: [String], at time: TimeInterval, speaking: [String]? = nil) {
        let state = clock.snapshot
        let hostTime = hostStart + time
        guard state.pausedAt == nil, sampleStart >= (state.resumedAt ?? 0) else { return }
        let names = ScreenSpeakerNames.candidates(in: lines), me = ScreenSpeakerNames.owner(in: lines)
        let single = ScreenSpeakerNames.singleNames(in: lines), count = ScreenSpeakerNames.participantCount(in: lines)
        let marked = speaking.map { ScreenSpeakerNames.candidates(in: $0) + ScreenSpeakerNames.singleNames(in: $0) }
        samples.withLock { $0.append(ScreenNameSample(time: state.elapsed(at: hostTime), names: names, me: me.isEmpty ? nil : me,
                                                      single: single.isEmpty ? nil : single, count: count, speaking: marked)) }
    }

    enum Marks {
        /// The names marked, and the burst's middle, when they were marked.
        case marked([String], at: TimeInterval)
        /// The tiles moved during the burst; found again next tick.
        case unread
        /// The room closed, or reads ran too slow to keep holding the tree.
        case gone
    }

    /// The tiles the held Meet room marks as speaking now, from a burst of
    /// reads of their looks.
    private func readSpeaking(_ pid: pid_t) async -> Marks {
        guard let tiles = holding?.tiles else { return .gone }
        let start = Date()
        var reading: TimeInterval = 0
        let read = { () -> [String: String]? in
            let began = Date(); defer { reading += Date().timeIntervalSince(began) }
            return CallWindowText.looks(tiles)
        }
        guard let first = read() else { return moved(pid) }
        var reads = [first]
        for gap in Self.burstGaps {
            try? await Task.sleep(for: gap)
            if Task.isCancelled { return .unread }
            guard let next = read() else { return moved(pid) }
            reads.append(next)
        }
        slowBursts = reading > Self.slowBurst ? slowBursts + 1 : 0
        if slowBursts >= Self.slowLimit { holdingTooSlow = true; return .gone }
        let middle = start.addingTimeInterval(Date().timeIntervalSince(start) / 2)
        return .marked(SpeakingTiles.speaking(reads), at: middle.timeIntervalSince(startedAt))
    }

    /// A tag stopped showing its name: the held elements may now be someone
    /// else's tile, so none of this burst counts, and the tiles are found again.
    private func moved(_ pid: pid_t) -> Marks {
        refind(pid) ?? .unread
    }

    /// Finds the tiles again, every `browserTreeEvery` ticks and when they
    /// moved, and records the page's text from the same walk: the tiles
    /// leave out the owner's tile and the participant count, and without
    /// Screen Recording the page is their only source (Codex on #239). Nil
    /// while the hold goes on. A walk slower than `slowBurst` on `slowLimit`
    /// walks in a row ends the hold, as slow reads do (Neon on #239).
    private func refind(_ pid: pid_t) -> Marks? {
        let began = Date()
        guard let page = CallWindowText.meetPage(pid: pid), !page.tiles.isEmpty else { return .gone }
        if !Task.isCancelled { record(page.lines, at: Date().timeIntervalSince(startedAt)) }
        holding = (pid, page.tiles)
        slowWalks = Date().timeIntervalSince(began) > Self.slowBurst ? slowWalks + 1 : 0
        if slowWalks >= Self.slowLimit { holdingTooSlow = true; return .gone }
        return nil
    }

    static func finishPulse(_ pid: pid_t, defaults: UserDefaults = .standard,
                            switchOff: @escaping @Sendable (pid_t) -> Bool = ScreenNameSampler.switchOff) async -> Bool {
        guard Task.isCancelled else { return switchOff(pid) }
        // Stop's cleanup may have finished before Chromium applied the enable.
        let closed = await shutdownPulse(pid, switchOff: switchOff).value
        // An earlier read-back from Stop may have cleared the recovery entry.
        if !closed { savePulse(pid, active: true, defaults: defaults) }
        return closed
    }

    private static func shutdownPulse(_ pid: pid_t, switchOff: @escaping @Sendable (pid_t) -> Bool) -> Task<Bool, Never> {
        // The cancelled sampler must not collapse the pauses between retries.
        Task.detached {
            for attempt in 0..<3 {
                if switchOff(pid) { return true }
                if attempt < 2 { try? await Task.sleep(for: .milliseconds(500)) }
            }
            return false
        }
    }

    /// Ends the hold, and switches AXEnhancedUserInterface off in the browser
    /// this sampler switched it on in, with retries: Chrome may not answer
    /// while it builds the tree. A failure leaves it to the pulse retries.
    func letGo(switchOff: (pid_t) -> Bool = ScreenNameSampler.switchOff) async {
        holding = nil
        guard let held = lastPulse else { return }
        lastPulse = nil
        for attempt in 0..<3 {
            guard !Task.isCancelled else { return }
            if switchOff(held) { forgetPulse(held); return }
            if attempt < 2 {
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { return }
            }
        }
    }

    @discardableResult
    func claimPulse(_ pid: pid_t, defaults: UserDefaults = .standard) -> Bool {
        let claimed = pulses.withLock { state in
            guard !state.stopped, !Task.isCancelled else { return false }
            state.tries[pid] = 0
            return true
        }
        guard claimed else { return false }
        lastPulse = pid
        Self.savePulse(pid, active: true, defaults: defaults)
        return true
    }

    private func forgetPulse(_ pid: pid_t) {
        if lastPulse == pid { lastPulse = nil }
        pulses.withLock { $0.tries[pid] = nil }
    }

    func retryPulses(except held: pid_t?, defaults: UserDefaults = .standard,
                     switchOff: (pid_t) -> Bool = ScreenNameSampler.switchOff) {
        for pid in pendingPulses where pid != held {
            guard !Task.isCancelled else { return }
            let tries = pulses.withLock { state in
                state.tries[pid, default: 0] += 1
                return state.tries[pid, default: 0]
            }
            if switchOff(pid) || (tries >= 3 && !Task.isCancelled) {
                if held == nil { forgetPulse(pid) }
                else { pulses.withLock { $0.tries[pid] = nil } }
                Self.savePulse(pid, active: false, defaults: defaults)
            }
        }
    }

    static func savedPulses(_ defaults: UserDefaults) -> Set<pid_t> {
        // Older builds stored one integer.
        let values = defaults.array(forKey: pulsedKey) as? [Int] ?? [defaults.integer(forKey: pulsedKey)]
        return Set(values.compactMap { $0 > 0 ? pid_t(exactly: $0) : nil })
    }

    private static let pulseLock = NSLock()
    private static func savePulse(_ pid: pid_t, active: Bool, defaults: UserDefaults = .standard) {
        pulseLock.withLock {
            var saved = savedPulses(defaults)
            guard saved.contains(pid) != active else { return }
            if active { saved.insert(pid) } else { saved.remove(pid) }
            if saved.isEmpty { defaults.removeObject(forKey: pulsedKey) }
            else if saved.count == 1, let only = saved.first { defaults.set(Int(only), forKey: pulsedKey) }
            else { defaults.set(saved.map { Int($0) }, forKey: pulsedKey) }
        }
    }

    /// Chrome opens its web pages' accessibility tree only while
    /// AXEnhancedUserInterface is on; AXManualAccessibility, which
    /// `AccessibilityWaker` sets, returns -25205 and opens nothing. MEASURED
    /// 2026-11-28 on the Mac mini, Chrome on vdo.ninja from a cold start:
    /// 55 elements and no names until it is set; 161 with the three name
    /// tags 2 s after; 55 again the moment it is set back to false, which
    /// also stops the window-move animation it causes. So the read happens
    /// with it on, and it is always switched off after, even on cancel. When
    /// something else already keeps it on (VoiceOver, Voice Control, a window
    /// manager), the tree is open and is read on every tick without touching
    /// it (`webTreeIsOpen`), so their view of Chrome never changes (agy on #146).
    /// The caller switches it off (`switchOff`) and confirms it.
    static func openWebTree(_ pid: pid_t) async -> Bool {
        guard !Task.isCancelled else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        // A crash inside the pulse would leave Chrome animating; the next sampler switches it off.
        savePulse(pid, active: true)
        guard !Task.isCancelled else { return false }
        AXUIElementSetAttributeValue(app, enhancedUI, kCFBooleanTrue)
        // Stop may have cleared the recovery entry while the enable was in flight.
        if Task.isCancelled { savePulse(pid, active: true); return false }
        try? await Task.sleep(for: .milliseconds(2500))
        return !Task.isCancelled
    }

    /// Sets it back to false; true once a read-back shows it off, the
    /// browser cannot report it at all, or it has quit. Chrome returns an
    /// error code even for a write that works (-25208), so only the
    /// read-back says; a write or read that times out while Chrome builds the
    /// tree it just opened keeps the pulse ours, to retry (agy, Codex on #146).
    static func switchOff(_ pid: pid_t) -> Bool {
        // VoiceOver keeps the tree open for its user, whoever switched it on.
        if NSWorkspace.shared.isVoiceOverEnabled { savePulse(pid, active: false); return true }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        AXUIElementSetAttributeValue(app, enhancedUI, kCFBooleanFalse)
        var value: CFTypeRef?
        let read = AXUIElementCopyAttributeValue(app, enhancedUI, &value)
        let off = read == .success ? (value as? Bool) != true
            : read == .attributeUnsupported || read == .noValue || NSRunningApplication(processIdentifier: pid) == nil
        if off { savePulse(pid, active: false) }
        return off
    }

    /// Nil when the read fails or times out: the setting may be another
    /// tool's, and a pulse would switch it off under them (Fable on #146).
    static func webTreeIsOpen(_ pid: pid_t) -> Bool? {
        if NSWorkspace.shared.isVoiceOverEnabled { return true }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, enhancedUI, &value) {
        case .success: return (value as? Bool) == true
        case .attributeUnsupported, .noValue: return false
        default: return nil
        }
    }

    /// Switches off a pulse a crashed or quit app left on, if that browser
    /// still runs. Called at launch, off the main thread since Chrome can take
    /// up to the 1 s timeout to answer, and when a sampler starts.
    public static func endLeftoverPulse() {
        for pid in savedPulses(.standard) {
            // The pid may now be another app's.
            if isChromium(pid) { _ = switchOff(pid) }
            else { savePulse(pid, active: false) }
        }
    }

    // Computed: a stored static CFString is not Sendable under Swift 6.
    private static var enhancedUI: CFString { "AXEnhancedUserInterface" as CFString }
    private static let pulsedKey = "screenNamesPulsedBrowserPID"

    static func isChromium(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        // An installed web app's shim holds no framework of its own; only Chromium makes them.
        if let id = app.bundleIdentifier, webAppBrowser(id) != nil { return true }
        return app.bundleURL.map { !TypingInserter.chromiumMajorVersions(in: $0).isEmpty } == true
    }

    /// The browser whose installed web app `bundleID` is, by `CallDetector.webAppPIDs`'s rule.
    static func webAppBrowser(_ bundleID: String) -> String? {
        CallApps.browsers.first { !CallDetector.webAppPIDs(of: $0, in: [(bundleID: bundleID, pid: 0)]).isEmpty }
    }

    /// The call's own window, read even while other windows cover it (a shared
    /// screen, a document the user works in). Never the whole display: other
    /// apps' names (a dictation app, a chat, a document) are not the meeting's.
    /// Nil when the call has no window to read, a minimized one say.
    private func capture() async throws -> CGImage? {
        guard let bundleID else { return nil }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let windows = content.windows.filter { window in
            // The read process's windows. Without Accessibility there is no
            // pid: the app's windows, a browser's with its web apps' (Codex on #307).
            window.windowLayer == 0 && window.frame.width >= 320
                && pid.map { window.owningApplication?.processID == $0 }
                    ?? window.owningApplication.map { [$0.bundleIdentifier, Self.webAppBrowser($0.bundleIdentifier)].contains(bundleID) } == true
        }
        // A browser has other windows; the call is the one whose tab is a call
        // page. Its title is the page's own ("Owner" on vdo.ninja), so the
        // address read through Accessibility says which, matched by frame;
        // without Accessibility only a title naming the site can. A joined
        // room wins over the same app's call-site pages, which include chats
        // (Codex on #146).
        let known: (joined: [CallWindow], pages: [CallWindow]) = pid.map { CallWindowText.callWindowFrames(pid: $0, chats: chats) } ?? (joined: [], pages: [])
        // Same frame within 2 pt; of two windows with one frame (both zoomed),
        // the one whose title starts the AX title.
        let matching = { (known: [CallWindow]) -> [SCWindow] in
            let near = windows.filter { window in
                known.contains { abs($0.frame.minX - window.frame.minX) < 2 && abs($0.frame.minY - window.frame.minY) < 2
                    && abs($0.frame.width - window.frame.width) < 2 && abs($0.frame.height - window.frame.height) < 2 }
            }
            guard near.count > 1 else { return near }
            let titled = near.filter { window in
                window.title.map { title in !title.isEmpty && known.contains { $0.title.hasPrefix(title) } } == true
            }
            return titled.isEmpty ? near : titled
        }
        let joined = matching(known.joined)
        let meeting = !joined.isEmpty ? joined : matching(known.pages) + windows.filter { window in
            window.title.map { title in CallApps.meetingPages.contains { CallApps.shows(title, page: $0) } } == true
        }
        let candidates = meeting.isEmpty && !CallApps.browsers.contains(bundleID) ? windows : meeting
        // On screen first (a window on another Space still counts), then the largest.
        let rank = { (window: SCWindow) in (window.isOnScreen ? 1 : 0, window.frame.width * window.frame.height) }
        guard let window = candidates.max(by: { rank($0) < rank($1) }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let pixels = CGSize(width: filter.contentRect.width * CGFloat(filter.pointPixelScale),
                            height: filter.contentRect.height * CGFloat(filter.pointPixelScale))
        let scale = min(1, Self.maxPixels / max(pixels.width, pixels.height, 1))
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(pixels.width * scale))
        configuration.height = max(1, Int(pixels.height * scale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Text lines in the image. Name tags are small, so each quarter of the
    /// frame is read on its own as well; Vision scales a region of interest up.
    static func read(_ image: CGImage) throws -> [String] {
        let regions = [CGRect(x: 0, y: 0, width: 1, height: 1),
                       CGRect(x: 0, y: 0, width: 0.55, height: 0.55), CGRect(x: 0.45, y: 0, width: 0.55, height: 0.55),
                       CGRect(x: 0, y: 0.45, width: 0.55, height: 0.55), CGRect(x: 0.45, y: 0.45, width: 0.55, height: 0.55)]
        let requests = regions.map { region in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.regionOfInterest = region
            return request
        }
        try VNImageRequestHandler(cgImage: image).perform(requests)
        var lines: [String] = []
        for request in requests {
            for observation in request.results ?? [] {
                guard let top = observation.topCandidates(1).first, top.confidence >= 0.4,
                      !lines.contains(top.string) else { continue }
                lines.append(top.string)
            }
        }
        return lines
    }
}
#endif
