import XCTest
import os
import VoiceIQSpeech
@testable import VoiceIQCore

final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@MainActor
final class DictationCoordinatorTests: XCTestCase {

    // MARK: Fakes

    /// Sendable by hand: each test drives it one step at a time, so its
    /// state is never touched from two places at once.
    final class FakeCapture: AudioCapturing, @unchecked Sendable {
        var onRMS: (@Sendable (Float) -> Void)?
        var onFirstAudio: (@Sendable () -> Void)?
        var onToneReady: (@Sendable () -> Void)?
        var onDeviceChange: (@Sendable (String) -> Void)?
        var onWriteFailure: (@Sendable () -> Void)?
        var onEngineDied: (@Sendable (String) -> Void)?
        var onSamples: (@Sendable ([Int16]) -> Void)?
        /// Guards the state below: start runs off the main actor.
        private let lock = NSLock()
        private var _startError: Error?
        private var _started = false
        private var _stopCount = 0
        private var _cutoff: UInt64?
        private var _stoppedWhileStarting = false
        private var inStart = false
        private var _gate: DispatchSemaphore?
        private var _whenStarting: (@Sendable () -> Void)?
        var stopping: HeldCall?
        private var _result = AudioCaptureResult(framesWritten: 16_000, durationSeconds: 1.0)
        nonisolated(unsafe) private static var _inStartCount = 0
        nonisolated(unsafe) private static var _overlappingStarts = false
        /// Read by stop(), off the main actor.
        var result: AudioCaptureResult {
            get { locked { _result } }
            set { locked { _result = newValue } }
        }
        /// Runs as start() begins, on the start's thread.
        var whenStarting: (@Sendable () -> Void)? {
            get { locked { _whenStarting } }
            set { locked { _whenStarting = newValue } }
        }

        private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        var startError: Error? {
            get { locked { _startError } }
            set { locked { _startError = newValue } }
        }
        /// While set, start() blocks until the test signals it: a slow start
        /// the test ends when it has acted, not after a fixed time.
        var startGate: DispatchSemaphore? {
            get { locked { _gate } }
            set { locked { _gate = newValue } }
        }
        var isStarting: Bool { locked { inStart } }
        var started: Bool { locked { _started } }
        var stopCount: Int { locked { _stopCount } }
        var stoppedWhileStarting: Bool { locked { _stoppedWhileStarting } }
        /// Two captures were starting at once, across every FakeCapture.
        static var overlappingStarts: Bool {
            get { startsLock.lock(); defer { startsLock.unlock() }; return _overlappingStarts }
            set { startsLock.lock(); _overlappingStarts = newValue; startsLock.unlock() }
        }
        private static let startsLock = NSLock()

        func start(writingTo url: URL) throws {
            let (error, gate, hook) = locked { () -> (Error?, DispatchSemaphore?, (@Sendable () -> Void)?) in
                inStart = true
                return (_startError, _gate, _whenStarting)
            }
            hook?()
            Self.startsLock.lock()
            Self._inStartCount += 1
            if Self._inStartCount > 1 { Self._overlappingStarts = true }
            Self.startsLock.unlock()
            defer {
                Self.startsLock.lock(); Self._inStartCount -= 1; Self.startsLock.unlock()
                locked { inStart = false }
            }
            gate?.wait()
            if let error { throw error }
            locked { _started = true }
        }
        var cutoff: UInt64? { locked { _cutoff } }
        func endInput(at time: UInt64) { locked { _cutoff = time } }
        func stop() async -> AudioCaptureResult {
            locked {
                if inStart { _stoppedWhileStarting = true }
                _stopCount += 1
            }
            await stopping?.hold()
            return locked { _result }
        }
    }

    struct FakeTranscription: TranscriptionServicing {
        var result: Result<TranscriptionResult, TranscriptionError> =
            .success(TranscriptionResult(rawTranscript: "raw", cleanedTranscript: "clean", modelID: "test"))
        /// Runs inside the call: a test moves its clock here, or holds the
        /// call open until it has acted mid-flight.
        var during: (@MainActor @Sendable () async -> Void)?
        /// Audio sent to the cloud transcriber.
        let audioCalls = CallCount()
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            audioCalls.add()
            await during?()
            switch result {
            case .success(let r): return r
            case .failure(let e): throw e
            }
        }
    }

    /// Holds a fake call open until the test releases it.
    /// A finish before the hold, or a second hold, never leaves a call stuck.
    @MainActor final class HeldCall {
        private(set) var started = false
        private var finished = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func hold() async {
            started = true
            guard !finished else { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func finish() {
            finished = true
            let pending = waiters
            waiters.removeAll()
            pending.forEach { $0.resume() }
        }
    }

    final class FakeInserter: TextInserting {
        var outcome: InsertionOutcome = .inserted
        var checking: HeldCall?
        private(set) var insertedText: String?
        private(set) var insertedTexts: [String] = []
        func insert(_ text: String, context: DictationContext) async -> InsertionOutcome {
            insertedText = text
            insertedTexts.append(text)
            await checking?.hold()
            return outcome
        }
    }

    /// Hands out a different text for each dictation, in order.
    final class SequencedTranscription: TranscriptionServicing, @unchecked Sendable {
        private var replies: [String]
        /// The pill note a reply's result carries, by its text.
        var notices: [String: String] = [:]
        /// A reply held open until the test releases it, by its text.
        var held: [String: HeldCall] = [:]
        /// The texts whose call has returned, in order.
        @MainActor private(set) var returned: [String] = []
        init(_ replies: [String]) { self.replies = replies }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            let reply = await MainActor.run { replies.removeFirst() }
            if let call = held[reply] { await call.hold() }
            await MainActor.run { returned.append(reply) }
            return TranscriptionResult(rawTranscript: reply, cleanedTranscript: reply, modelID: "test",
                                       notice: notices[reply])
        }
    }

    private var capture: FakeCapture!
    private var inserter: FakeInserter!
    private var fakeNow = Date()
    private var inPasswordField = false
    private var sandbox: URL!

    override func setUp() async throws {
        try await super.setUp()
        // Never touch the user's real recordings from tests.
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("gt-tests-\(UUID().uuidString)", isDirectory: true)
        FileLayout.overrideRoot = sandbox
    }

    override func tearDown() async throws {
        FileLayout.overrideRoot = nil
        if let sandbox {
            try? FileManager.default.removeItem(at: sandbox)
        }
        try await super.tearDown()
    }

    private func makeCoordinator(
        transcription: TranscriptionServicing = FakeTranscription(),
        passwordFieldFocused: @escaping @MainActor () -> Bool = { false }
    ) -> DictationCoordinator {
        capture = FakeCapture()
        inserter = FakeInserter()
        fakeNow = Date()
        let coordinator = DictationCoordinator(
            audioFactory: { [capture] in capture! },
            transcription: transcription,
            insertion: inserter,
            now: { [weak self] in self?.fakeNow ?? Date() },
            // Never read the host's focused field.
            passwordFieldFocused: passwordFieldFocused
        )
        lastCoordinator = coordinator
        return coordinator
    }

    private var lastCoordinator: DictationCoordinator?

    /// Gives queued main-actor work a few ticks to run. Only for checking that
    /// something has *not* happened while a start, call or turn is held;
    /// waits for a state use `waitUntil` or `recording`.
    private func pump() async {
        for _ in 0..<8 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    /// Polls until `condition` holds, for up to about 10 s on a loaded machine.
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<5000 {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        if !condition() { XCTFail("waited about 10 s and the condition never held", file: file, line: line) }
    }

    /// Waits for the deferred, off-main engine start to reach recording.
    private func recording(_ c: DictationCoordinator, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil({ if case .recording = c.state { true } else { false } }, file: file, line: line)
    }

    /// Waits until the coordinator has taken in the last level the fake mic
    /// sent; levels arrive in order on the main actor.
    private func heard(_ level: Float, _ c: DictationCoordinator, file: StaticString = #filePath, line: UInt = #line) async {
        let rms = AudioLevelCurve.rms(fromLevel: level)
        await waitUntil({ c.micRMS == rms }, file: file, line: line)
    }

    /// Waits for the finalize Task chain to reach a terminal state.
    private func settle(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil({ lastCoordinator?.state.isTerminal ?? true }, file: file, line: line)
    }

    // MARK: Tests

    /// Recording ends at key-up, even mid-word: no listening past it.
    func testReleaseMidWordStopsImmediately() async {
        let c = makeCoordinator()
        c.handle(.begin)
        await recording(c)
        capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.9)) // loud speech at the moment of release
        await heard(0.9, c)
        let release = DispatchTime.now().uptimeNanoseconds
        c.handle(.finalize)
        let returned = DispatchTime.now().uptimeNanoseconds
        XCTAssertTrue((release...returned).contains(capture.cutoff ?? 0), "Stop must cut off input before yielding")
        await waitUntil { capture.stopCount == 1 }
        XCTAssertEqual(capture.stopCount, 1)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
    }

    #if os(macOS)
    func testHotkeyCutsInputBeforeTheIntentConsumerCanRun() async throws {
        let c = makeCoordinator()
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        c.handle(.begin)
        c.handle(.lockIn)
        await recording(c)
        // A prior insertion is blocking the consumer. The tap runs on its own
        // thread and a pill-started recording looks like .begin to the grammar.
        let before = DispatchTime.now().uptimeNanoseconds
        await Task.detached { engine.onIntent?(.begin, true) }.value
        let end = try XCTUnwrap(capture.cutoff)
        XCTAssertTrue((before...DispatchTime.now().uptimeNanoseconds).contains(end))
        XCTAssertEqual(c.state, .recording(locked: true))
        let stop = await presses.next()
        XCTAssertEqual(stop?.intent, .finalize)
        c.handle(try XCTUnwrap(stop))
        await settle()
        XCTAssertEqual(capture.cutoff, end, "The main actor cannot extend the tap's cutoff")
        XCTAssertEqual(c.state, .done(.inserted))
    }

    func testFirstLongCancelKeepsRecordingAndQueuedCancelCannotStopARetry() async throws {
        let c = makeCoordinator()
        fakeNow = Date().addingTimeInterval(-20)
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        c.handle(.begin)
        await recording(c)
        engine.onIntent?(.cancel, false)
        XCTAssertNil(capture.cutoff)
        let question = await presses.next()
        XCTAssertTrue(try XCTUnwrap(question).asksToCancel)
        engine.onIntent?(.cancel, false)
        XCTAssertNotNil(capture.cutoff)
        let confirmed = await presses.next()
        let cancel = try XCTUnwrap(confirmed)
        XCTAssertFalse(cancel.asksToCancel)
        c.handle(.cancel) // The pill got there first.
        await waitUntil { c.capturesInFlight == 0 }
        c.handle(.begin)
        await recording(c)
        c.handle(cancel)
        XCTAssertEqual(c.state, .recording(locked: false))
        c.handle(.cancel)
        await waitUntil { c.capturesInFlight == 0 }
    }

    func testRefusedHotkeyDuringFinalizeDoesNotSwallowEscape() async throws {
        try await refuseStart(escapeQueued: false)
        try await refuseStart(escapeQueued: true)
    }

    private func refuseStart(escapeQueued: Bool) async throws {
        let c = makeCoordinator()
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        let drain = HeldCall()
        capture.stopping = drain
        defer { drain.finish() }
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await waitUntil { drain.started }
        engine.onIntent?(.begin, true)
        if escapeQueued { engine.onIntent?(.cancel, false) }
        let busy = await presses.next()
        XCTAssertFalse(c.handle(try XCTUnwrap(busy)))
        XCTAssertEqual(c.state, .finalizing)
        if !escapeQueued { engine.onIntent?(.cancel, false) }
        let escape = await presses.next()
        c.handle(try XCTUnwrap(escape))
        XCTAssertEqual(c.state, .cancelled)
        drain.finish()
        await waitUntil { c.capturesInFlight == 0 && c.state.isTerminal }
        XCTAssertNil(inserter.insertedText)
    }

    func testCancellingAQueuedStartLeavesAnOlderWriterAlone() async throws {
        let writer = HeldCall()
        let c = makeCoordinator(transcription: FakeTranscription(during: { await writer.hold() }))
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await waitUntil { writer.started }
        engine.onIntent?(.begin, true)
        engine.onIntent?(.cancel, false)
        let start = await presses.next()
        let cancel = await presses.next()
        c.handle(try XCTUnwrap(start))
        c.handle(try XCTUnwrap(cancel))
        XCTAssertEqual(c.state, .transcribing)
        writer.finish()
        await settle()
        XCTAssertEqual(inserter.insertedTexts, ["clean"])
    }

    func testSupersededBeginCannotRefuseTheNextPress() async throws {
        for duringLookup in [false, true] {
            let engine = EventTapEngine()
            let restart = {
                engine.onIntent?(.finalize, true)
                engine.onIntent?(.begin, true)
            }
            inPasswordField = true
            let c = makeCoordinator(passwordFieldFocused: { [unowned self] in
                if duringLookup && inPasswordField { restart() }
                return inPasswordField
            })
            var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
            engine.onIntent?(.begin, true)
            if !duringLookup { restart() }
            let old = await presses.next()
            XCTAssertFalse(c.handle(try XCTUnwrap(old)))
            XCTAssertNil(c.coachingHint)
            let stop = await presses.next()
            let next = await presses.next()
            c.handle(try XCTUnwrap(stop))
            inPasswordField = false
            XCTAssertTrue(c.handle(try XCTUnwrap(next)))
            await recording(c)
            c.handle(.cancel)
            await waitUntil { c.capturesInFlight == 0 }
        }
    }

    func testIdleEscapeLeavesPasswordHintAlone() async throws {
        let c = makeCoordinator(passwordFieldFocused: { true })
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        XCTAssertFalse(c.handle(.begin))
        engine.onIntent?(.cancel, false)
        let escape = await presses.next()
        XCTAssertFalse(c.handle(try XCTUnwrap(escape)))
        XCTAssertEqual(c.coachingHint, "Can't dictate into a password field")
    }

    func testPressAndStopQueuedTogetherCannotStartTheMicAfterStop() async throws {
        let c = makeCoordinator()
        let engine = EventTapEngine()
        var presses = c.hotkeyPresses(from: engine).makeAsyncIterator()
        engine.onIntent?(.begin, true)
        engine.onIntent?(.lockIn, true)
        engine.onIntent?(.finalize, true)
        let press = await presses.next()
        c.handle(try XCTUnwrap(press))
        await pump()
        XCTAssertFalse(capture.started)
        XCTAssertEqual(c.state, .idle)
    }
    #endif

    /// A focused password field refuses the dictation before anything is
    /// recorded; once focus leaves it, the next press records.
    func testPasswordFieldRefusesBeginUntilFocusLeaves() async {
        inPasswordField = true
        let c = makeCoordinator(passwordFieldFocused: { [unowned self] in inPasswordField })
        XCTAssertFalse(c.handle(.begin))
        await pump()
        XCTAssertFalse(capture.started)
        XCTAssertEqual(c.coachingHint, "Can't dictate into a password field")

        inPasswordField = false
        XCTAssertTrue(c.handle(.begin))
        await pump()
        XCTAssertTrue(capture.started)
        XCTAssertEqual(c.state, .recording(locked: false))
    }

    /// A password field that took focus by insert time holds the text in
    /// History: the dictation ends held, not inserted or copied.
    func testPasswordFieldAtInsertHoldsTheText() async {
        let c = makeCoordinator()
        inserter.outcome = .blockedSecureField
        c.handle(.begin)
        await pump()
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.heldForSecureField))
    }

    /// The engine reporting started is not audio: the session says it is
    /// hearing the mic only once the first buffer arrives (Hex a2d940e3).
    func testAudioFlowsOnlyAfterTheFirstBuffer() async {
        let c = makeCoordinator()
        c.handle(.begin)
        XCTAssertFalse(c.audioFlowing)
        await recording(c)
        XCTAssertEqual(c.state, .recording(locked: false))
        XCTAssertFalse(c.audioFlowing)

        capture.onFirstAudio?()
        await waitUntil { c.audioFlowing }
        XCTAssertTrue(c.audioFlowing)
        XCTAssertFalse(c.toneReady)
        capture.onToneReady?()
        await waitUntil { c.toneReady }
        XCTAssertTrue(c.toneReady)

        c.handle(.finalize)
        XCTAssertFalse(c.toneReady)
        XCTAssertFalse(c.audioFlowing)
        await settle()
        c.handle(.begin)
        await recording(c)
        XCTAssertFalse(c.audioFlowing, "the next dictation starts without audio")
    }

    #if os(macOS)
    func testStalledMicPressTimesOutAndReleasesAfterStart() async throws {
        let live = QuietLive(text: "")
        let c = makeCoordinator(transcription: live)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        capture.startGate = gate
        capture.result = AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        c.handle(.begin)
        await waitUntil { capture.isStarting }
        XCTAssertEqual(live.cancellations.value, 0)
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(c.state, .failed(.noAudio))
        XCTAssertNotNil(capture.cutoff, "A timeout ends input even while the start is still blocked")
        XCTAssertEqual(live.cancellations.value, 1)
        XCTAssertEqual(capture.stopCount, 0)
        gate.signal()
        await waitUntil { c.capturesInFlight == 0 }
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertEqual(c.state, .failed(.noAudio))
        XCTAssertTrue(c.activeSessionFolders.isEmpty)
    }

    func testStalledMicPressDoesNotTrapNextPress() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        var made: [FakeCapture] = []
        let c = DictationCoordinator(audioFactory: {
            let next = FakeCapture()
            if made.isEmpty { next.startGate = gate }
            made.append(next)
            return next
        }, transcription: FakeTranscription(), insertion: FakeInserter(), passwordFieldFocused: { false })
        c.handle(.begin)
        await waitUntil { made.first?.isStarting == true }
        c.handle(.cancel)
        XCTAssertTrue(c.handle(.begin))
        guard made.count == 2 else { return XCTFail("Expected a second capture") }
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(c.state, .failed(.noAudio))
        XCTAssertFalse(made[1].started)
        XCTAssertEqual(made[0].stopCount, 0)
        gate.signal()
        await waitUntil { c.capturesInFlight == 0 }
        XCTAssertFalse(made[1].started)
        XCTAssertEqual(made[0].stopCount, 1)
        XCTAssertTrue(c.handle(.begin))
        await recording(c)
        c.handle(.cancel)
        await waitUntil { c.capturesInFlight == 0 }
    }

    func testStalledMicPressReleasedWhileStartingTimesOut() async throws {
        let live = QuietLive(text: "")
        let c = makeCoordinator(transcription: live)
        var discarded = false
        c.onSessionDiscard = { _ in discarded = true }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        capture.startGate = gate
        capture.result = AudioCaptureResult(framesWritten: 160_000, durationSeconds: 10)
        c.handle(.begin)
        await waitUntil { capture.isStarting }
        c.handle(.finalize)
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(c.state, .failed(.noAudio))
        XCTAssertEqual(live.cancellations.value, 1)
        XCTAssertEqual(capture.stopCount, 0)
        gate.signal()
        await waitUntil { c.activeSessionFolders.isEmpty }
        XCTAssertTrue(discarded, "Audio arriving after a failed start must not appear in History")
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertEqual(c.state, .failed(.noAudio))
    }
    #endif

    /// A slow mic start (a cold Bluetooth input) leaves the main actor free, and a
    /// cancel during it stops the engine only once the start has returned.
    func testCancelDuringASlowStartWaitsForIt() async {
        let c = makeCoordinator()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() } // never leave a start blocked
        capture.startGate = gate
        c.handle(.begin)
        await waitUntil { capture.isStarting }
        XCTAssertEqual(c.state, .warming, "the main actor runs while the mic starts")
        c.handle(.cancel)
        await pump()
        XCTAssertEqual(capture.stopCount, 0, "the stop waits for the start")
        XCTAssertEqual(c.capturesInFlight, 1, "VoiceOver must wait even though the pill says cancelled")
        gate.signal()
        await waitUntil { c.capturesInFlight == 0 }
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertFalse(capture.stoppedWhileStarting)
        XCTAssertNotEqual(c.state, .recording(locked: false), "a cancelled session never starts recording")
    }

    /// A quick tap during a slow start is a blip, not "no audio": the time
    /// the stop spends waiting for the start does not count as holding.
    func testQuickTapDuringASlowStartIsSilentNotAnError() async {
        let c = makeCoordinator()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() } // never leave a start blocked
        capture.startGate = gate
        capture.result = AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        c.handle(.begin)
        await waitUntil { capture.isStarting }
        XCTAssertEqual(c.state, .warming, "the stop comes mid-start")
        fakeNow = fakeNow.addingTimeInterval(0.4)
        c.handle(.finalize)
        XCTAssertNotNil(capture.cutoff, "A late engine start cannot extend the recording")
        // The fake clock stands still, so let it move as a real one would
        // while the stop waits for the start.
        fakeNow = fakeNow.addingTimeInterval(1.0)
        await pump()
        XCTAssertEqual(capture.stopCount, 0, "the stop waits for the start")
        XCTAssertEqual(c.capturesInFlight, 1, "finalizing is too early for speech")
        gate.signal()
        await waitUntil { c.state.isTerminal }
        XCTAssertEqual(c.capturesInFlight, 0)
        XCTAssertEqual(c.state, .done(.silent))
        XCTAssertFalse(capture.stoppedWhileStarting)
    }

    /// A start that fails while a stop waits for it reports the start's
    /// failure, as a start that failed on its own does.
    func testStopDuringAStartThatFailsReportsTheFailure() async {
        let c = makeCoordinator()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() } // never leave a start blocked
        capture.startGate = gate
        capture.startError = AudioCaptureEngine.CaptureError.noInputDevice
        capture.result = AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        c.handle(.begin)
        await waitUntil { capture.isStarting }
        XCTAssertEqual(c.state, .warming, "the stop comes mid-start")
        c.handle(.finalize)
        gate.signal()
        await waitUntil { c.state.isTerminal }
        XCTAssertEqual(c.state, .failed(.noMicrophone))
    }

    /// Cancel during a slow start, then press again at once: the second
    /// start waits until the first capture has started and stopped.
    func testBeginAfterCancelDuringAStartDoesNotOverlapStarts() async {
        FakeCapture.overlappingStarts = false
        var made: [FakeCapture] = []
        let firstStopsAtSecondStart = OSAllocatedUnfairLock<Int?>(initialState: nil)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() } // never leave a start blocked
        let c = DictationCoordinator(
            audioFactory: {
                let next = FakeCapture()
                // The first start is held until the second press has come.
                if made.isEmpty { next.startGate = gate }
                if let first = made.first {
                    next.whenStarting = { firstStopsAtSecondStart.withLock { $0 = first.stopCount } }
                }
                made.append(next)
                return next
            },
            transcription: FakeTranscription(),
            insertion: FakeInserter(),
            now: { Date() },
            passwordFieldFocused: { false }
        )
        c.handle(.begin)
        await waitUntil { made.first?.isStarting == true }
        XCTAssertEqual(c.state, .warming, "the cancel comes mid-start")
        c.handle(.cancel)
        c.handle(.begin)
        // The second start must wait for the first, still held here.
        await pump()
        XCTAssertFalse(made.count > 1 && (made[1].isStarting || made[1].started), "the second start waits")
        XCTAssertEqual(c.capturesInFlight, 2)
        gate.signal()
        await waitUntil { c.state == .recording(locked: false) }
        XCTAssertEqual(c.capturesInFlight, 1, "the first stop must not release speech into the second recording")
        XCTAssertEqual(c.state, .recording(locked: false))
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made.first?.stopCount, 1)
        XCTAssertEqual(firstStopsAtSecondStart.withLock { $0 }, 1, "the first capture stopped before the second started")
        XCTAssertFalse(FakeCapture.overlappingStarts, "two mic starts ran at once")
    }

    func testRetryCannotReuseADrainingRecorder() async {
        enum Exit: CaseIterable { case failedStart, cancel, cancelDuringFinalize }
        for exit in Exit.allCases {
            let c = makeCoordinator()
            let drain = HeldCall()
            capture.stopping = drain
            if exit == .failedStart { capture.startError = AudioCaptureEngine.CaptureError.noInputDevice }
            XCTAssertTrue(c.handle(.begin))
            if exit != .failedStart {
                await recording(c)
                c.handle(exit == .cancel ? .cancel : .finalize)
            }
            await waitUntil { drain.started }
            if exit == .cancelDuringFinalize { c.handle(.cancel) }
            let retries = CallCount()
            capture.startError = nil
            capture.whenStarting = { retries.add() }
            XCTAssertTrue(c.handle(.begin))
            await pump()
            XCTAssertEqual(retries.value, 0, "\(exit): the old recording still owns the engine")
            XCTAssertEqual(c.state, .warming, "\(exit)")
            drain.finish()
            await recording(c)
            XCTAssertEqual(retries.value, 1)
            c.handle(.finalize)
            await settle()
            XCTAssertEqual(c.state, .done(.inserted))
            XCTAssertEqual(capture.stopCount, 2)
            XCTAssertEqual(c.capturesInFlight, 0)
        }
    }

    func testCancellingAWaitingRetryLeavesTheOldTailAndAFreshRecorderAlone() async {
        let old = FakeCapture(), fresh = FakeCapture()
        let drain = HeldCall()
        old.stopping = drain
        var engines = [old, old, fresh]
        let c = DictationCoordinator(audioFactory: { engines.removeFirst() }, transcription: FakeTranscription(),
                                     insertion: FakeInserter(), passwordFieldFocused: { false })
        c.handle(.begin)
        await recording(c)
        let lateFailure = old.onEngineDied
        c.handle(.cancel)
        await waitUntil { drain.started }
        let end = old.cutoff
        c.handle(.begin)
        c.handle(.cancel)
        XCTAssertEqual(old.cutoff, end)
        c.handle(.begin)
        await recording(c)
        lateFailure?("Mic disconnected")
        await pump()
        XCTAssertEqual(c.state, .recording(locked: false))
        XCTAssertEqual(old.stopCount, 1)
        drain.finish()
        c.handle(.cancel)
        await waitUntil { c.capturesInFlight == 0 }
        XCTAssertEqual(fresh.stopCount, 1)
    }

    func testHappyPathInserts() async {
        let c = makeCoordinator()
        c.handle(.begin)
        await recording(c)
        XCTAssertEqual(c.state, .recording(locked: false))
        XCTAssertTrue(capture.started)

        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
        XCTAssertEqual(inserter.insertedText, "clean")
        XCTAssertEqual(c.lastResult, "clean")
    }


    /// History shows each step of a dictation; the one model call that hears
    /// and writes it is the transcription step.
    func testInsertedDictationKeepsItsStepTimes() async throws {
        // The model call takes 0.3 s on the coordinator's clock, whatever the
        // machine's load, and nothing else moves it.
        var transcription = FakeTranscription()
        transcription.during = { [weak self] in self?.fakeNow += 0.3 }
        let c = makeCoordinator(transcription: transcription)
        var last: SessionMeta?
        c.onSessionUpdate = { meta, _ in last = meta }
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))

        let steps = try XCTUnwrap(last?.steps)
        XCTAssertNil(steps.writing, "one call: there is no separate writing step")
        XCTAssertEqual(steps.transcription, 0.3, accuracy: 0.000_1, "the 0.3 s model call")
        XCTAssertEqual(steps.finishRecording, 0, accuracy: 0.000_1, "no time passed before the call")
        XCTAssertEqual(try XCTUnwrap(steps.insert), 0, accuracy: 0.000_1, "no time passed while inserting")
        let pipeline = try XCTUnwrap(last?.pipelineSeconds)
        let sum = steps.finishRecording + steps.transcription + (steps.writing ?? 0) + (steps.insert ?? 0)
        XCTAssertEqual(pipeline, sum, accuracy: 0.000_1, "the steps add up to the pipeline shown above them")
    }

    func testVoiceStopOnlyEndsTheMatchingHandsFreeSessionOnce() async throws {
        let c = makeCoordinator()
        c.handle(.begin)
        await recording(c)
        let folder = try XCTUnwrap(c.activeSessionFolders.first)
        let id = try XCTUnwrap(SessionMeta.read(from: folder)?.id)
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        let stop = VoiceStop(phrase: phrase, body: "current")
        c.stopByVoice(stop, sessionID: id)
        XCTAssertEqual(c.state, .recording(locked: false))
        c.handle(.lockIn)
        c.stopByVoice(stop, sessionID: UUID())
        XCTAssertEqual(c.state, .recording(locked: true))
        c.stopByVoice(stop, sessionID: id)
        c.stopByVoice(VoiceStop(phrase: phrase, body: "duplicate"), sessionID: id)
        XCTAssertEqual(SessionMeta.read(from: folder)?.voiceStop, stop)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertEqual(inserter.insertedTexts.count, 1)
        XCTAssertEqual(SessionMeta.read(from: folder)?.voiceStop, stop)
    }

    func testFirstTalkPressAfterVoiceStopStartsDuringTranscription() async throws {
        let first = HeldCall()
        defer { first.finish() }
        let transcription = SequencedTranscription(["first", "second"])
        transcription.held["first"] = first
        let c = makeCoordinator(transcription: transcription)
        var key = HotkeyProcessor()
        c.onVoiceStop = { key.reset() }
        for intent in key.handle(.hotkeyDown, at: 0).intents { c.handle(intent) }
        _ = key.handle(.hotkeyUp, at: 0.1)
        await waitUntil { c.state == .recording(locked: true) }
        let folder = try XCTUnwrap(c.activeSessionFolders.first)
        let id = try XCTUnwrap(SessionMeta.read(from: folder)?.id)
        let stop = VoiceStop(phrase: try XCTUnwrap(StopPhrase("finish now")), body: "first")
        c.stopByVoice(stop, sessionID: UUID())
        XCTAssertTrue(key.isSessionActive)
        c.stopByVoice(stop, sessionID: id)
        XCTAssertFalse(key.isSessionActive)
        await waitUntil { first.started }
        XCTAssertEqual(c.state, .transcribing)
        let next = key.handle(.hotkeyDown, at: 5).intents
        guard next == [.begin, .lockIn] else { return XCTFail("Talk emitted \(next) after voice stop") }
        for intent in next { c.handle(intent) }
        await waitUntil { c.state == .recording(locked: true) }
        XCTAssertTrue(c.hasBackgroundJobs)
        c.handle(.finalize)
        first.finish()
        await settle()
        XCTAssertEqual(inserter.insertedTexts, ["first", "second"])
    }

    func testVoiceCommandAloneFinishesWithoutRetryOrInsertion() async throws {
        let cloud = FakeTranscription()
        let c = makeCoordinator(transcription: cloud)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let store = try HistoryStore(databaseURL: sandbox.appendingPathComponent("history.sqlite"))
        var discarded: UUID?
        c.onSessionUpdate = { store.upsert(meta: $0, folder: $1) }
        c.onSessionDiscard = { id in
            store.delete(id: id.uuidString, removeFolder: false)
            discarded = id
        }
        c.handle(.begin)
        c.handle(.lockIn)
        await waitUntil { c.state == .recording(locked: true) }
        let folder = try XCTUnwrap(c.activeSessionFolders.first)
        let id = try XCTUnwrap(SessionMeta.read(from: folder)?.id)
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        c.stopByVoice(VoiceStop(phrase: phrase, body: ""), sessionID: id)
        XCTAssertEqual(c.state, .cancelled)
        XCTAssertTrue(store.allIDsForTesting().isEmpty)
        let interrupted = try XCTUnwrap(SessionMeta.read(from: folder))
        await waitUntil { discarded == id }
        XCTAssertTrue(store.allIDsForTesting().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))

        // Restore the disk state from before the drain finished, as after a crash.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        interrupted.write(to: folder)
        try Data([1]).write(to: FileLayout.audioCAF(in: folder))
        await RecoveryScanner(store: store, transcription: cloud).scanAndRecover()
        XCTAssertTrue(store.allIDsForTesting().isEmpty)
        XCTAssertEqual(cloud.audioCalls.value, 0)
        XCTAssertTrue(inserter.insertedTexts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testCancelWhileVoiceStopDrainsKeepsOnlyRealDictation() async throws {
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        for body in ["", "Keep this."] {
            let c = makeCoordinator()
            var discarded: UUID?
            c.onSessionDiscard = { discarded = $0 }
            c.handle(.begin)
            c.handle(.lockIn)
            await waitUntil { c.state == .recording(locked: true) }
            let folder = try XCTUnwrap(c.activeSessionFolders.first)
            let id = try XCTUnwrap(SessionMeta.read(from: folder)?.id)
            capture.result = AudioCaptureResult(framesWritten: 16_000 * 60, durationSeconds: 60)
            c.stopByVoice(VoiceStop(phrase: phrase, body: body), sessionID: id)
            XCTAssertEqual(c.state, body.isEmpty ? .cancelled : .finalizing)
            c.handle(.cancel)
            await waitUntil { discarded != nil || c.coachingHint != nil }
            if body.isEmpty {
                XCTAssertEqual(discarded, id)
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            } else {
                let kept = try XCTUnwrap(SessionMeta.read(from: folder))
                XCTAssertEqual(kept.status, .cancelled)
                XCTAssertEqual(kept.voiceStop?.body, body)
            }
        }
    }

    func testLockInMarksHandsFree() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.lockIn) // arrives during warming — latched, applied on engineStarted
        await waitUntil { c.state == .recording(locked: true) }
        XCTAssertEqual(c.state, .recording(locked: true))
    }

    func testZeroFramesOnRealHoldIsNoAudioFailure() async {
        let c = makeCoordinator()
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        fakeNow += 2.0 // a deliberate 2s hold with zero buffers = engine race (F21)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .failed(.noAudio))
        XCTAssertNil(inserter.insertedText)
    }

    func testZeroFramesOnQuickBlipIsSilent() async {
        let c = makeCoordinator()
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 0, durationSeconds: 0)
        c.handle(.finalize) // released almost immediately — first buffer never landed
        await settle()
        XCTAssertEqual(c.state, .done(.silent), "an accidental blip is not a mic failure")
    }

    // Storage policy: what History doesn't show, we don't store.

    func testSilentSessionDiscardsArtifacts() async {
        let c = makeCoordinator()
        var discarded: UUID?
        c.onSessionDiscard = { discarded = $0 }
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 3_000, durationSeconds: 0.19)
        fakeNow += 2.0
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.silent))
        XCTAssertNotNil(discarded, "micro-clip artifacts must be discarded")
    }

    func testShortCancelDiscardsButLongCancelKeeps() async {
        let c = makeCoordinator()
        var discarded: UUID?
        c.onSessionDiscard = { discarded = $0 }
        // Short cancel → discard.
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 16_000, durationSeconds: 1.0)
        c.handle(.cancel)
        await waitUntil { discarded != nil }
        XCTAssertNotNil(discarded, "1s cancel leaves no trace")
        // Long cancel → kept (recoverable from History).
        discarded = nil
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 16_000 * 60, durationSeconds: 60)
        c.handle(.cancel)
        // The keep-or-discard decision follows the engine stop; a kept
        // recording says so.
        await waitUntil { c.coachingHint != nil }
        XCTAssertNil(discarded, "a 60s cancelled recording stays recoverable")
    }

    func testMicroClipNeverUploads() async {
        var t = FakeTranscription()
        t.result = .failure(.network("should never be called")) // upload would fail loudly
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 3_000, durationSeconds: 0.19)
        fakeNow += 2.0
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.silent), "0.19s can't contain a word — classified locally")
    }

    /// A short word released at once is transcribed; a short quiet clip is not.
    func testShortClipIsSentOnlyWhenClearlySpoken() async {
        var t = FakeTranscription()
        t.result = .failure(.network("should never be called"))
        let quiet = makeCoordinator(transcription: t)
        quiet.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 4_800, durationSeconds: 0.3, peakLevel: 0.12)
        fakeNow += 2.0
        quiet.handle(.finalize)
        await settle()
        XCTAssertEqual(quiet.state, .done(.silent), "room tone in a short tap is not a word")

        let spoken = makeCoordinator()
        spoken.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 4_800, durationSeconds: 0.3, peakLevel: 0.9)
        fakeNow += 2.0
        spoken.handle(.finalize)
        await settle()
        XCTAssertEqual(spoken.state, .done(.inserted), "a loud 0.3 s \"Hi\" must not be deleted unheard")

        // Sent but answered with no text: a failure to retry, not silence to delete.
        var empty = FakeTranscription()
        empty.result = .failure(.emptyTranscript)
        let dropped = makeCoordinator(transcription: empty)
        var discarded: [UUID] = []
        dropped.onSessionDiscard = { discarded.append($0) }
        dropped.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 4_800, durationSeconds: 0.3, peakLevel: 0.9)
        fakeNow += 2.0
        dropped.handle(.finalize)
        await settle()
        XCTAssertNotEqual(dropped.state, .done(.silent))
        XCTAssertTrue(discarded.isEmpty, "the recording stays for Retry")
    }

    func testEngineStartFailureNamesTheMissingMic() async {
        let c = makeCoordinator()
        capture.startError = AudioCaptureEngine.CaptureError.noInputDevice
        var discarded: UUID?
        c.onSessionDiscard = { discarded = $0 }
        c.handle(.begin)
        await waitUntil { c.state.isTerminal }
        // Honest taxonomy: no input device ≠ "mic didn't start"; and zero frames
        // means nothing storable — no dead-end Failed row (production pass 2).
        XCTAssertEqual(c.state, .failed(.noMicrophone))
        await waitUntil { c.capturesInFlight == 0 }
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertNotNil(discarded)
    }

    func testApprovalDrainsForegroundAndDetachedDictationsOnce() async throws {
        struct Service: TranscriptionServicing {
            let gate: HeldCall
            let approved = CallCount()
            let uploads = CallCount()
            func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
                await gate.hold()
                if approved.value == 0 {
                    return try await CloudTranscriptionService(clients: .keyless)
                        .transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context)
                }
                uploads.add()
                return TranscriptionResult(rawTranscript: "Test", cleanedTranscript: "Test", modelID: "test")
            }
        }
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let previous = SettingsStore().cloudProvider
        defer { SettingsStore().setCloudProvider(previous) }
        for provider in CloudProvider.allCases {
            SettingsStore().setCloudProvider(provider)
            let store = try HistoryStore(databaseURL: sandbox.appendingPathComponent(provider.rawValue + ".sqlite"))
            let service = Service(gate: HeldCall())
            let c = makeCoordinator(transcription: service)
            c.onSessionUpdate = { meta, folder in store.upsert(meta: meta, folder: folder) }
            var detached: [DictationCoordinator.DetachedResult] = []
            c.onDetachedResult = { detached.append($0) }
            c.handle(.begin)
            await recording(c)
            c.handle(.finalize)
            await waitUntil { service.gate.started }
            XCTAssertTrue(c.handle(.begin))
            await recording(c)
            c.handle(.finalize)
            service.gate.finish()
            await settle()
            await waitUntil { !c.hasBackgroundJobs }
            XCTAssertEqual(c.state, .done(.waitingForApproval))
            XCTAssertEqual(detached, [.outcome(.waitingForApproval)])
            let pending = store.retryableRecords()
            XCTAssertEqual(pending.count, 2, provider.displayName)
            for record in pending {
                XCTAssertEqual(record.errorCode, "approval")
                try Data([1]).write(to: FileLayout.audioCAF(in: record.folderURL))
            }
            let queue = RetryQueue(store: store, transcription: service, hasKey: { service.approved.value > 0 })
            queue.start()
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(service.uploads.value, 0)
            XCTAssertEqual(store.retryableRecords().count, 2)
            service.approved.add()
            NotificationCenter.default.post(name: .apiKeySaved, object: nil)
            NotificationCenter.default.post(name: .apiKeySaved, object: nil)
            await waitUntil { service.uploads.value >= 2 && !queue.draining }
            XCTAssertEqual(service.uploads.value, 2)
            await queue.drain()
            XCTAssertEqual(service.uploads.value, 2)
            XCTAssertTrue(store.retryableRecords().isEmpty)
            for record in pending { XCTAssertEqual(store.record(id: record.id)?.status, "recovered") }
        }
    }

    func testTranscriptionAuthFailure() async throws {
        var t = FakeTranscription()
        t.result = .failure(.auth)
        let c = makeCoordinator(transcription: t)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let store = try HistoryStore(databaseURL: sandbox.appendingPathComponent("auth.sqlite"))
        c.onSessionUpdate = { meta, folder in store.upsert(meta: meta, folder: folder) }
        c.handle(.begin)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .failed(.auth))
        XCTAssertEqual(store.records(limit: 1).first?.errorCode, "auth")
        XCTAssertTrue(store.retryableRecords().isEmpty)
    }

    // Production pass 2 P0: Esc during transcription must honor the keep rule
    // using the PERSISTED duration — capture is gone by then, and reading 0
    // destroyed recordings of any length.

    func testEscDuringTranscribingKeepsLongRecording() async {
        let call = HeldCall() // still in flight when cancel lands
        defer { call.finish() }
        var t = FakeTranscription()
        t.during = { await call.hold() }
        let c = makeCoordinator(transcription: t)
        capture.result = AudioCaptureResult(framesWritten: 16_000 * 60, durationSeconds: 60)
        var discarded: UUID?
        c.onSessionDiscard = { discarded = $0 }
        var lastMeta: SessionMeta?
        c.onSessionUpdate = { meta, _ in lastMeta = meta }

        c.handle(.begin)
        c.handle(.finalize)
        await waitUntil { call.started }
        XCTAssertEqual(c.state, .transcribing)
        c.handle(.cancel)

        XCTAssertEqual(c.state, .cancelled)
        XCTAssertNil(discarded, "a 60s recording must survive an in-flight Esc")
        XCTAssertEqual(lastMeta?.status, .cancelled)
        XCTAssertEqual(lastMeta?.audioDurationSeconds, 60)
    }

    func testEscDuringTranscribingStillDiscardsShortRecording() async {
        let c = makeCoordinator()
        capture.result = AudioCaptureResult(framesWritten: 16_000 * 3, durationSeconds: 3)
        var discarded: UUID?
        c.onSessionDiscard = { discarded = $0 }

        c.handle(.begin)
        c.handle(.finalize)
        c.handle(.cancel)

        XCTAssertEqual(c.state, .cancelled)
        // The keep-or-discard decision waits for the engine stop.
        await waitUntil { discarded != nil }
        XCTAssertNotNil(discarded, "a 3s deliberate cancel still discards")
    }

    // Production pass 2 P0: a second finalize while in flight must be a pure
    // no-op — it used to stop capture again and clobber meta to failed/no_audio.

    func testSecondFinalizeWhileInFlightIsIgnored() async {
        // The call stays in flight until the test releases it, so the second
        // finalize always lands mid-call, however slow the machine is.
        let call = HeldCall()
        defer { call.finish() }
        var t = FakeTranscription()
        t.during = { await call.hold() }
        let c = makeCoordinator(transcription: t)
        var statuses: [SessionMeta.Status] = []
        c.onSessionUpdate = { meta, _ in statuses.append(meta.status) }

        c.handle(.begin)
        c.handle(.finalize)
        await waitUntil { call.started }
        XCTAssertTrue(call.started, "the transcription call started")
        XCTAssertEqual(c.state, .transcribing)
        c.handle(.finalize) // pill Stop double-click / second voiceiq://stop
        XCTAssertEqual(c.state, .transcribing)
        await pump()
        XCTAssertEqual(capture.stopCount, 1, "second finalize must not stop capture again")

        call.finish()
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
        XCTAssertFalse(statuses.contains(.failed), "no false Failed row from the double stop")
    }

    // A chord only reaches the coordinator within a second of the press, so
    // the session it cancels is the chord's own, hands-free or not.

    func testAccidentalChordCancelsYoungHandsFreeSession() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.lockIn)
        await waitUntil { c.state == .recording(locked: true) }
        XCTAssertEqual(c.state, .recording(locked: true))
        c.handle(.abortAccidental)
        XCTAssertEqual(c.state, .cancelled)
    }

    func testAccidentalChordStillCancelsOwnYoungSession() async {
        let c = makeCoordinator()
        c.handle(.begin)
        await recording(c)
        XCTAssertEqual(c.state, .recording(locked: false))
        c.handle(.abortAccidental)
        XCTAssertEqual(c.state, .cancelled)
    }

    func testAccidentalChordIgnoredWhileInFlight() async {
        // The call stays in flight until the test releases it, so the state
        // is checked mid-call however slow the machine is.
        let call = HeldCall()
        defer { call.finish() }
        var t = FakeTranscription()
        t.during = { await call.hold() }
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        c.handle(.finalize)
        c.handle(.abortAccidental)
        // Capture teardown (tail drain) completes off the main path.
        await waitUntil { call.started }
        XCTAssertEqual(c.state, .transcribing, "transcript is sacred")
        call.finish()
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
    }

    func testCancelStopsCapture() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.cancel)
        XCTAssertEqual(c.state, .cancelled, "feedback is immediate, teardown is not")
        XCTAssertNotNil(capture.cutoff)
        await waitUntil { capture.stopCount == 1 }
        XCTAssertEqual(capture.stopCount, 1)
        XCTAssertNil(inserter.insertedText)
    }

    // Audit #1: a stray begin must never destroy an in-flight session.

    func testBeginDuringTranscriptionDoesNotCancelIt() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.finalize)
        XCTAssertFalse(c.handle(.begin), "refused: session active")
        await settle()
        XCTAssertEqual(c.state, .done(.inserted), "the in-flight transcript is sacred")
        XCTAssertEqual(inserter.insertedText, "clean")
    }

    /// A press while the last dictation is still being written starts a new
    /// one at once, and the texts land in the order they were spoken even
    /// when the second is written first.
    func testNewDictationWhileTheLastIsTranscribingInsertsInSpokenOrder() async {
        await assertDetachedFirstJob(notice: nil, reports: .outcome(.inserted))
    }

    /// A background job's writer note (no gateway balance) still reaches the app.
    func testDetachedDictationKeepsItsWriterNote() async {
        await assertDetachedFirstJob(notice: "Inserted as heard: offline",
                                     reports: .insertedWithNotice("Inserted as heard: offline"))
    }

    private func assertDetachedFirstJob(notice: String?, reports expected: DictationCoordinator.DetachedResult) async {
        // The first job is held until the second's text is ready, so the
        // second is always written first, however slow the machine is.
        let first = HeldCall()
        defer { first.finish() }
        let transcription = SequencedTranscription(["first", "second"])
        transcription.notices["first"] = notice
        transcription.held["first"] = first
        let c = makeCoordinator(transcription: transcription)
        var detachedResults: [DictationCoordinator.DetachedResult] = []
        c.onDetachedResult = { detachedResults.append($0) }
        var transcripts: [String] = []
        c.onSessionUpdate = { meta, _ in if let raw = meta.rawTranscript, !transcripts.contains(raw) { transcripts.append(raw) } }
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await waitUntil { first.started }
        XCTAssertEqual(c.state, .transcribing)

        XCTAssertTrue(c.handle(.begin), "accepted: the first job moves to the background")
        await recording(c)
        XCTAssertEqual(c.state, .recording(locked: false))
        XCTAssertTrue(c.hasBackgroundJobs)
        c.handle(.finalize)
        await waitUntil { transcription.returned == ["second"] }
        XCTAssertEqual(transcription.returned, ["second"], "the second job's text is ready first")
        // The second job reaches its insert turn, which waits for the first.
        await waitUntil { transcripts.contains("second") }
        await pump()
        XCTAssertEqual(inserter.insertedTexts, [], "the second waits for the first's turn")
        first.finish()
        await settle()

        XCTAssertEqual(c.state, .done(.inserted))
        XCTAssertEqual(inserter.insertedTexts, ["first", "second"])
        XCTAssertEqual(detachedResults, [expected])
        XCTAssertFalse(c.hasBackgroundJobs)
    }

    /// A job that fails while the one before it still runs must not let the
    /// next one jump ahead of that earlier job.
    func testAFailedMiddleJobKeepsTheSpokenOrder() async {
        let turns = InsertTurns()
        let first = turns.take(), middle = turns.take(), last = turns.take()
        @MainActor final class Order { var order: [String] = [] }
        let log = Order()
        let lastInserts = Task { @MainActor in
            await last.waitForPrevious()
            log.order.append("last")
        }
        middle.finish() // failed early
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(log.order, [], "the last job still waits for the first")
        log.order.append("first")
        first.finish()
        await lastInserts.value
        XCTAssertEqual(log.order, ["first", "last"])
    }

    func testAStartDuringDeliveryDoesNotLoseThePressOrReplayTheWrite() async {
        let c = makeCoordinator(transcription: SequencedTranscription(["first", "second"]))
        let checking = HeldCall()
        defer { checking.finish() }
        inserter.checking = checking
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await waitUntil { checking.started }
        XCTAssertEqual(c.state, .inserting)
        XCTAssertTrue(c.handle(.begin))
        await recording(c)
        checking.finish()
        await waitUntil { !c.hasBackgroundJobs }
        XCTAssertEqual(c.state, .recording(locked: false))
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(inserter.insertedTexts, ["first", "second"])
        XCTAssertEqual(c.lastResult, "second")
    }

    func testCancelDuringInsertingRejectedCleanly() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
        // A stray cancel after completion must not corrupt anything (audit #10).
        c.handle(.cancel)
        XCTAssertEqual(c.state, .done(.inserted))
    }

    // Audit #3: permanent API failures are terminal, not retryable-forever.

    func testBadRequestSurfacesAsItsOwnFailure() async {
        var t = FakeTranscription()
        t.result = .failure(.badRequest("malformed request"))
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        c.handle(.finalize)
        await settle()
        // Surfaced as its own failure now — not buried under .validation.
        XCTAssertEqual(c.state, .failed(.badRequest))
    }

    // Silence is judged by audio energy, not duration (F9a vs F9b — dogfood bug).

    func testQuietLongHoldIsNoSpeechNotFailed() async {
        var t = FakeTranscription()
        t.result = .failure(.emptyTranscript)
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 48_000, durationSeconds: 3.0, peakLevel: 0.01)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.silent), "a quiet 3s hold is 'no speech', never Failed")
    }

    func testSmartVoiceDeletionFinishesWithoutInsertingOrFailing() async throws {
        var turns = GeminiLiveTurns(smart: true)
        _ = try turns.receive(["inputTranscription": [:]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "1s", phrase: nil)
        var blank = turns
        blank.flushed()
        XCTAssertThrowsError(try blank.draft(), "A blank first turn is not a deletion")
        _ = try turns.receive(["inputTranscription": ["text": "Send it today."]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "2s", phrase: nil)
        _ = try turns.receive(["inputTranscription": [:]], phrase: nil)
        _ = try turns.receive([:], activity: "ACTIVITY_END", offset: "3s", phrase: nil)
        turns.flushed()
        let transcript = AssemblyAIClient.Transcript(text: try turns.draft(), words: [],
                                                     model: GeminiLiveTranscription.model, audioSeconds: 3)
        var t = FakeTranscription()
        t.result = .success(try CloudTranscriptionService.smartResult(transcript, context: DictationContext(), replacements: []))
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        await recording(c)
        let folder = try XCTUnwrap(c.activeSessionFolders.first)
        capture.result = AudioCaptureResult(framesWritten: 48_000, durationSeconds: 3, peakLevel: 0.6)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .cancelled)
        XCTAssertTrue(inserter.insertedTexts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testLoudShortUtteranceWithEmptyTranscriptIsAFailure() async {
        // Audit #13: a loud 1s "Hi!" that comes back empty is a dropped transcript.
        var t = FakeTranscription()
        t.result = .failure(.emptyTranscript)
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 16_000, durationSeconds: 1.0, peakLevel: 0.6)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .failed(.validation), "speech energy + no transcript = retryable failure")
    }

    func testEmptyTranscriptWithSpeechEnergyIsARealFailure() async {
        var t = FakeTranscription()
        t.result = .failure(.emptyTranscript)
        let c = makeCoordinator(transcription: t)
        c.handle(.begin)
        capture.result = AudioCaptureResult(framesWritten: 48_000, durationSeconds: 3.0, peakLevel: 0.5)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .failed(.validation), "speech energy + no transcript = retryable failure")
    }

    func testClipboardFallbackOutcome() async {
        let c = makeCoordinator()
        c.handle(.begin)
        inserter.outcome = .fellBackToClipboard
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.copiedToClipboard))
    }

    func testBeginWhileActiveIsIgnored() {
        let c = makeCoordinator()
        c.handle(.begin)
        let stateBefore = c.state
        c.handle(.begin)
        XCTAssertEqual(c.state, stateBefore)
    }

    func testNewSessionAfterCompletion() async {
        let c = makeCoordinator()
        c.handle(.begin)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.inserted))
        // FakeCapture is reused by the factory; reset its state via a new begin.
        c.handle(.begin)
        await recording(c)
        XCTAssertEqual(c.state, .recording(locked: false))
    }
}


// MARK: - Noise-aware energy gates

@MainActor
extension DictationCoordinatorTests {

    private struct QuietStream: DictationStream {
        let text: String
        let cancellations: CallCount
        var heardSpeech: Bool { !text.isEmpty }
        func append(_ samples: [Int16]) {}
        func observeStopPhrase(_ phrase: StopPhrase, _ body: @escaping @Sendable (VoiceStop) -> Void) {}
        func finish(timeout: TimeInterval) async throws -> String { text }
        func cancel() { cancellations.add() }
    }

    private struct QuietLive: TranscriptionServicing {
        let text: String
        let cancellations = CallCount()
        func listen(context: DictationContext) -> LiveDictation? {
            LiveDictation(provider: .assemblyAI, stream: QuietStream(text: text, cancellations: cancellations))
        }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
            XCTFail("Silence should not trigger an upload")
            throw TranscriptionError.emptyTranscript
        }
        func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                        live: LiveDictation?, onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
            let stream = try XCTUnwrap(live?.stream)
            let words = try await stream.finish(timeout: 4)
            XCTAssertFalse(words.isEmpty, "An open stream alone is not speech")
            return TranscriptionResult(rawTranscript: words, cleanedTranscript: words, modelID: "test")
        }
    }

    func testSmartDraftPrecedesImmediateFinalButNeverReplaysAClear() async throws {
        let settings = SettingsStore()
        let original = settings.cloudProvider
        defer { settings.setCloudProvider(original) }
        settings.setCloudProvider(.gemini)
        let service = CloudTranscriptionService(clients: .keyless)
        var drafts: [String] = []
        for text in ["Ship tomorrow.", ""] {
            let stream = QuietStream(text: text, cancellations: CallCount())
            let result = try await service.transcribe(audioURL: FileLayout.recordingsRoot, durationSeconds: 1,
                context: DictationContext(), live: LiveDictation(provider: .gemini, stream: stream, smart: true),
                onHeard: { drafts.append($0) })
            XCTAssertEqual(result.cleanedTranscript, text)
            XCTAssertEqual(result.clearedByVoice, text.isEmpty)
        }
        XCTAssertEqual(drafts, ["Ship tomorrow."])
    }

    func testQuietLiveDictationKeepsWordsButDiscardsSilence() async {
        for (duration, text, keep) in [(1.0, "keep these words", true), (1.0, "", false),
                                       (0.3, "Hi", true), (0.19, "Hi", false)] {
            let c = makeCoordinator(transcription: QuietLive(text: text))
            capture.result = AudioCaptureResult(framesWritten: Int64(duration * 16_000), durationSeconds: duration, peakLevel: 0.03)
            c.handle(.begin)
            await recording(c)
            for _ in 0..<Int(duration * 10) { capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.029)) }
            capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.03))
            await heard(0.03, c)
            c.handle(.finalize)
            await settle()
            XCTAssertEqual(c.state, keep ? .done(.inserted) : .done(.silent), "\(duration)s")
            XCTAssertEqual(inserter.insertedTexts, keep ? [text] : [])
        }
    }

    /// Strictly safer, and unflagged: a quiet absolute peak that nonetheless rose
    /// far above a very quiet room is someone speaking softly, not a dead mic.
    /// This clause may only ever PREVENT a discard.
    func testQuietSpeechAboveAQuietRoomIsNotDiscarded() async {
        let c = makeCoordinator()
        var discarded: [UUID] = []
        c.onSessionDiscard = { discarded.append($0) }
        capture.result = AudioCaptureResult(
            framesWritten: 16_000, durationSeconds: 1.0, peakLevel: 0.03
        )
        c.handle(.begin)
        await recording(c)
        for _ in 0..<12 { capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.005)) }
        capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.03))
        await heard(0.03, c)
        capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.005))
        await heard(0.005, c)
        c.handle(.finalize)
        await settle()
        XCTAssertTrue(discarded.isEmpty, "24dB above the room is speech, whatever the absolute peak says")
        XCTAssertEqual(c.state, .done(.inserted))
    }

    /// Nothing measured the loudness at all ⇒ upload. A wasted round-trip costs a
    /// fraction of a cent; a discarded session costs the words.
    func testUnmeasuredPeakIsTreatedAsSpeech() async {
        let c = makeCoordinator()
        var discarded: [UUID] = []
        c.onSessionDiscard = { discarded.append($0) }
        capture.result = AudioCaptureResult(
            framesWritten: 16_000, durationSeconds: 1.0,
            peakLevel: 0, writtenPeakLevel: 0, peakIsTrustworthy: false
        )
        c.handle(.begin)
        await recording(c)
        c.handle(.finalize)
        await settle()
        XCTAssertTrue(discarded.isEmpty, "unknown loudness must never be read as silence")
        XCTAssertEqual(c.state, .done(.inserted))
    }

    /// An empty transcript in a loud room is not a failure — and the recording is
    /// KEPT, because a high absolute peak means the judgement could be wrong and
    /// Retry has to still exist when it is.
    func testEmptyTranscriptInLoudRoomIsSilentButKeepsTheRecording() async {
        var transcription = FakeTranscription()
        transcription.result = .failure(.emptyTranscript)
        let c = makeCoordinator(transcription: transcription)
        var discarded: [UUID] = []
        var updates: [SessionMeta] = []
        c.onSessionDiscard = { discarded.append($0) }
        c.onSessionUpdate = { meta, _ in updates.append(meta) }
        capture.result = AudioCaptureResult(
            framesWritten: 16_000, durationSeconds: 1.0, peakLevel: 0.5
        )
        c.handle(.begin)
        await recording(c)
        for _ in 0..<12 { capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.4)) }
        capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.5))
        await heard(0.5, c)
        capture.onRMS?(AudioLevelCurve.rms(fromLevel: 0.0))
        await heard(0.0, c)
        c.handle(.finalize)
        await settle()
        XCTAssertEqual(c.state, .done(.silent), "the model is right: there was no speech above that room")
        XCTAssertEqual(c.lastSilenceReason, .tooNoisy)
        XCTAssertTrue(discarded.isEmpty, "keep the audio — Retry must remain possible")

        // Asserting the discard did NOT happen is only half the promise. The pill
        // says "saved to History", so the row must actually be REACHABLE: .silent
        // is excluded by HistoryStore's visible filter AND is purge-eligible in
        // RetentionPolicy, so writing it would delete the audio behind a message
        // claiming we kept it.
        let meta = try! XCTUnwrap(updates.last, "a row must be written at all")
        XCTAssertEqual(meta.status, .failed, ".silent rows are invisible in History and get purged")
        XCTAssertEqual(meta.errorCode, "tooNoisy")
    }
}
