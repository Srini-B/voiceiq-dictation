import AVFoundation
import Accelerate
#if os(macOS)
import CoreAudio
#endif
import Foundation
import VoiceIQObjC

/// The crash-safe recorder.
///
/// Invariants (docs/design/product-reliability.md — never-lose-words):
///  - CAF/LPCM written incrementally from the first buffer; a `kill -9` at any
///    moment leaves a playable file (CAF needs no header finalization).
///  - Device policy: record on the system default input. Pinning via
///    kAudioOutputUnitProperty_CurrentDevice or AUAudioUnit.setDeviceID leaves the
///    engine "running" with a dead tap (probed on macOS 26 — zero frames both
///    routes), so mid-session device changes are handled by rebuild + gap marker
///    instead (Wispr behavior). True pinning is a v1.x investigation (raw AUHAL).
///  - Zero frames captured is a detectable error state, never an empty transcript.
///
/// Sendable by hand: the audio thread, the write queue and the coordinator
/// share it. State they all touch is guarded by `stateLock`; the graph and
/// writer change only on the caller's start/stop sequence and on `queue`.
public final class AudioCaptureEngine: AudioCapturing, @unchecked Sendable {
    public var onRMS: (@Sendable (Float) -> Void)?
    public var onFirstAudio: (@Sendable () -> Void)?
    public var onToneReady: (@Sendable () -> Void)?
    private var toneGate = StartToneGate.finished
    public var onDeviceChange: (@Sendable (String) -> Void)?
    public var onWriteFailure: (@Sendable () -> Void)?
    public var onEngineDied: (@Sendable (String) -> Void)?
    /// Guarded by `stateLock`: the coordinator sets it while the write queue reads it.
    public var onSamples: (@Sendable ([Int16]) -> Void)? {
        get { stateLock.withLock { samplesHandler } }
        set { stateLock.withLock { samplesHandler = newValue } }
    }
    private var samplesHandler: (@Sendable ([Int16]) -> Void)?

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true
    )!

    private var engine: AVAudioEngine?
    private var converter: DictationInput?
    /// A graph built and prepared ahead of the key press, NOT started — no audio
    /// flows and no mic indicator until start(). Building it costs 75–135ms on a
    /// Bluetooth route (measured), which is exactly the window where the first
    /// words are lost, so it must never happen on the critical path.
    private var prewarmedDevice: AudioDeviceID?
    /// The input format the prepared graph was built for.
    private var prewarmedFormat: AudioDeviceQuery.InputFormat?
    private var isPrewarmed = false
    /// Parked while stop() waits for the HAL's in-flight buffer to land.
    private var tailWaiter: CheckedContinuation<Void, Never>?
    /// Host time (ns) of Stop. Set even if start hasn't returned. Keep it
    /// through the last queued buffer, independently of the drain timeout.
    /// Guarded by `stateLock`.
    private var inputCutoff: UInt64?
    private var writer: CAFWriter?
    /// The default input at session start — used to DETECT changes, never to pin.
    private var sessionDevice: AudioDeviceID?
    private var configObserver: NSObjectProtocol?

    private let queue = DispatchQueue(label: "io.blue.voiceiq.audio.write", qos: .userInitiated)
    private let stateLock = NSLock()
    private var framesWritten: Int64 = 0
    private var stopped = false
    private var startedAt: Date?
    private var gapMarkers: [Double] = []
    /// Circuit breaker: a config-change storm must never eat a session
    /// (the M2 field bug: rebuild → notification → rebuild, zero frames captured).
    private var rebuildCount = 0
    private let maxRebuildsPerSession = 5
    /// F22: sustained write failures (disk full) surface instead of silently
    /// eating audio while the level meter keeps dancing.
    private var consecutiveWriteFailures = 0
    private var writeFailureReported = false

    /// Level metering and the written peak run over 100 ms windows, the size
    /// the tap used to deliver: the discard gate, the noise floor and the
    /// waveform were tuned on 100 ms RMS, and the sink's ~10 ms buffers would
    /// read louder peaks. Write queue only.
    private var levelWindow = RMSWindow()
    private var levelWindowFrames = 4_800
    private var writtenWindow = RMSWindow()
    /// Host time (ns) the previous buffer's audio ran up to, nil at a new
    /// graph. Guarded by `stateLock`.
    private var capturedThrough: UInt64?
    /// Bumped by every graph built. A buffer the previous graph delivered,
    /// still queued after a rebuild, is dropped: it would reset the timeline
    /// and reach a converter made for another format. Guarded by `stateLock`.
    private var graphGeneration = 0
    private var peakLevel: Float = 0
    /// The authoritative peak: computed on the WRITE queue from the converted
    /// buffer, which is 16kHz mono Int16 by construction. No hardware change, no
    /// voice-processing format, and no aggregate device can ever blind it — which
    /// is what makes the tap-path metering failure survivable rather than fatal.
    private var writtenPeakLevel: Float = 0
    private var meteringDidRun = false
    private var meteringBlindReported = false
    private var writtenPeakDidRun = false
    /// Phase 0 instrumentation: engine.start() returning is NOT when audio starts
    /// flowing. The gap between them is where the first words go, and on a
    /// Bluetooth route it is a different order of magnitude than on the built-in
    /// mic — which is why any watchdog built on it must be per-transport.
    private var startedClock: DispatchTime?
    private var firstBufferLogged = false
    /// Bumped by every start(); a watchdog armed for an earlier session sees a
    /// different value and does nothing.
    private var startGeneration = 0
    private var noBufferRebuilds = 0

    /// `onEngineDied` message when the microphone never delivered audio.
    public static let noAudioMessage = "Mic didn't start"

    public init() {}

    // MARK: - Lifecycle

    /// Build + prepare the capture graph during idle so the key press only pays
    /// engine.start(). Safe to call repeatedly; cheap when already warm.
    public func prewarm() {
        guard !isPrewarmed else { return }
        // Not on a Bluetooth input: a prepared graph may hold the headset's
        // mic open and keep it in call-quality audio while the app sits idle.
        // Not measured (no headset on the test Mac, #260); Hex closes
        // Bluetooth mics after dictating for this reason (MIT,
        // github.com/anomalyco/hex 1374f33ea). Such an input starts cold.
        guard !AudioDeviceQuery.transportDescription().hasPrefix("bluetooth") else {
            Log.audio.info("prewarm skipped: Bluetooth input starts at the key press")
            return
        }
        do {
            _ = try buildEngine(reason: "prewarm", start: false)
            // The input changed to a headset while the graph was built.
            if AudioDeviceQuery.transportDescription().hasPrefix("bluetooth") {
                tearDownEngine()
                return
            }
            isPrewarmed = true
            prewarmedDevice = AudioDeviceQuery.defaultInputDevice()
            prewarmedFormat = engine.map { AudioDeviceQuery.InputFormat($0.inputNode.outputFormat(forBus: 0)) }
        } catch {
            // Prewarm is an optimization, never a failure mode — the session's
            // own start() will build fresh and report any real problem.
            Log.audio.info("prewarm skipped: \(String(describing: error), privacy: .public)")
            tearDownEngine()
            isPrewarmed = false
        }
    }

    public func start(writingTo url: URL) throws {
        let startClock = DispatchTime.now()
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - startClock.uptimeNanoseconds) / 1_000_000
            // Engine-start cost is the gap where speech can be lost — never a
            // mystery: Bluetooth routes cost far more than the built-in mic.
            Log.audio.info("capture start: \(ms, format: .fixed(precision: 1))ms on \(AudioInputDevices.currentDefaultName() ?? "unknown", privacy: .public)")
        }
        stateLock.lock()
        // A deferred start can arrive after Stop. It must not reset the
        // previous recording's measurements while the tail is draining.
        guard inputCutoff == nil else { stateLock.unlock(); return }
        framesWritten = 0
        stopped = false
        gapMarkers = []
        startedAt = Date()
        peakLevel = 0
        writtenPeakLevel = 0
        meteringDidRun = false
        writtenPeakDidRun = false
        firstBufferLogged = false
        startGeneration += 1
        noBufferRebuilds = 0
        let generation = startGeneration
        stateLock.unlock()
        queue.sync {
            levelWindow = RMSWindow()
            writtenWindow = RMSWindow()
            toneGate = .firstBuffer
        }
        startedClock = startClock

        writer = try CAFWriter(url: url, format: targetFormat)
        sessionDevice = AudioDeviceQuery.defaultInputDevice()
        rebuildCount = 0
        // Reuse the prepared graph unless the input device moved under us or
        // now runs in a different format. A graph built while the device was
        // changing format starts without error and never delivers a buffer:
        // reproduced 2026-09-30 after restarting coreaudiod, a graph built at
        // 44.1 kHz/2 ch against a device back at 48 kHz/8 ch a second later.
        let currentFormat = sessionDevice.flatMap(AudioDeviceQuery.inputFormat(of:))
        if isPrewarmed, prewarmedDevice == sessionDevice, let currentFormat, let prewarmedFormat, currentFormat != prewarmedFormat {
            Log.audio.info("prepared graph is \(prewarmedFormat.description, privacy: .public) but the input is \(currentFormat.description, privacy: .public) — building a fresh one")
            tearDownEngine()
        }
        if isPrewarmed, let engine, prewarmedDevice == sessionDevice {
            isPrewarmed = false
            do {
                guard try startGraph(engine) else { return }
                observeConfigurationChanges(of: engine)
                Log.audio.info("AudioCaptureEngine: engine running (warm start)")
                armFirstBufferWatchdog(generation: generation)
                return
            } catch {
                Log.audio.info("warm start failed — rebuilding: \(String(describing: error), privacy: .public)")
                tearDownEngine()
            }
        }
        isPrewarmed = false
        guard try buildAndStartEngine(reason: "start") else { return }
        armFirstBufferWatchdog(generation: generation)
    }

    public func endInput(at time: UInt64) {
        withStateLock {
            if inputCutoff == nil { inputCutoff = time }
        }
    }

    public func stop() async -> AudioCaptureResult {
        let keyUp = withStateLock { () -> UInt64? in
            guard !stopped else {
                // A reused recorder can get Stop without any start in between.
                // Consume that press's cutoff, not the next recording's audio.
                inputCutoff = nil
                return nil
            }
            startGeneration += 1 // disarms the first-buffer watchdog
            // Standalone users such as onboarding call stop() directly.
            if inputCutoff == nil { inputCutoff = DispatchTime.now().uptimeNanoseconds }
            return inputCutoff
        }

        if let keyUp {
            // Audio arrives in whole I/O buffers (~10 ms at 512 frames/48 kHz)
            // after the input's own latency, so tearing the engine down here
            // discards the end of the user's last word (never-lose-words).
            // Wait until the audio captured up to key-up has LANDED: a signal,
            // not a sleep, capped so a dead engine can never stall finalize.
            // Rebuilds run on the write queue, so the engine is read there.
            if queue.sync(execute: { engine?.isRunning == true }) {
                let before = withStateLock { framesWritten }
                await awaitTail(through: keyUp, timeoutSeconds: 0.16)
                let recovered = withStateLock { framesWritten } - before
                if recovered > 0 {
                    Log.audio.info("tail drained: +\(Double(recovered) / self.targetFormat.sampleRate * 1000, format: .fixed(precision: 0))ms written while stopping, up to key-up")
                }
            }
            // The teardown runs on the write queue after any rebuild already
            // queued (a config change, a first-buffer rebuild), so the
            // graph it started is the one stopped (Neon on #305).
            queue.sync { tearDownEngine() }
            // Then a barrier so every buffer the stopped engine delivered,
            // queued behind the teardown, lands before close. The converter
            // goes inside it: `ingest` reads it there.
            queue.sync {
                flushLevelWindows()
                converter = nil
            }
            // Only NOW refuse further buffers: setting this before the barrier is
            // what made the barrier a no-op for the tail it was meant to save.
            withStateLock {
                stopped = true
                inputCutoff = nil
            }
            writer?.close()
        } else {
            // No start: the previous recording's duration and peaks aren't ours.
            return AudioCaptureResult(framesWritten: 0, durationSeconds: 0, peakLevel: 0,
                                      writtenPeakLevel: 0, peakIsTrustworthy: false)
        }

        let (frames, gaps, peak, writtenPeak, metered, written) = withStateLock {
            (framesWritten, gapMarkers, peakLevel, writtenPeakLevel, meteringDidRun, writtenPeakDidRun)
        }
        // Migration evidence: gate on the tap peak, log both, flip only when real
        // sessions say they agree. The 16kHz resample drops everything above 8kHz
        // so they should track closely — but "should" is not how you move a
        // threshold that discards recordings.
        if metered, written {
            Log.audio.info("peak tap=\(peak, format: .fixed(precision: 3)) written=\(writtenPeak, format: .fixed(precision: 3)) delta=\(writtenPeak - peak, format: .fixed(precision: 3))")
        }
        // Tap metering blind (a format we could not read) but audio on disk: the
        // written peak IS the measurement. Only with neither is loudness unknown.
        let effectivePeak = metered ? peak : writtenPeak
        return AudioCaptureResult(
            framesWritten: frames,
            durationSeconds: Double(frames) / targetFormat.sampleRate,
            gapMarkers: gaps,
            peakLevel: effectivePeak,
            writtenPeakLevel: writtenPeak,
            peakIsTrustworthy: metered || written
        )
    }

    /// Resolves when audio captured up to `keyUp` is written (any buffer, when
    /// the input gives no host times), or when the cap expires, whichever
    /// comes first. Never resumes twice: the continuation is cleared under the
    /// lock before it is resumed.
    private func awaitTail(through keyUp: UInt64, timeoutSeconds: Double) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            stateLock.lock()
            guard !stopped, tailWaiter == nil, (capturedThrough ?? 0) < keyUp else {
                stateLock.unlock()
                continuation.resume()
                return
            }
            tailWaiter = continuation
            stateLock.unlock()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.resumeTailWaiter(for: keyUp)
            }
        }
    }

    /// NSLock cannot be locked across a suspension point; every async caller
    /// goes through this synchronous critical section instead.
    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private func resumeTailWaiter(for cutoff: UInt64? = nil) {
        stateLock.lock()
        // A timeout belonging to an earlier drain cannot wake a later one.
        let waiter = cutoff == nil || cutoff == inputCutoff ? tailWaiter : nil
        if waiter != nil { tailWaiter = nil }
        stateLock.unlock()
        waiter?.resume()
    }

    // MARK: - First-buffer watchdog

    /// How long a started engine may go without delivering a buffer before it
    /// is rebuilt. A graph can start without error and never deliver one:
    /// reproduced 2026-09-30 by restarting coreaudiod 3 s before start (zero
    /// frames, no error, no level, in 2 of 8 takes). Before this, the user spoke
    /// into it until key-up and only then saw "Mic didn't start in time".
    /// Measured first buffers: 298 ms on USB EarPods, about 100 ms on a
    /// virtual device; Bluetooth renegotiates into headset mode first, so it
    /// gets longer.
    static func firstBufferDeadline(transport: String) -> TimeInterval {
        transport.hasPrefix("bluetooth") ? 3.0 : 1.0
    }
    /// Rebuilds before giving up and telling the coordinator.
    static let maxNoBufferRebuilds = 1

    private func armFirstBufferWatchdog(generation: Int) {
        let deadline = Self.firstBufferDeadline(transport: AudioDeviceQuery.transportDescription())
        queue.asyncAfter(deadline: .now() + deadline) { [weak self] in
            self?.checkFirstBuffer(generation: generation, waited: deadline)
        }
    }

    /// Runs on the write queue, like the configuration-change rebuild.
    private func checkFirstBuffer(generation: Int, waited: TimeInterval) {
        stateLock.lock()
        let current = generation == startGeneration && !stopped && inputCutoff == nil
        let delivered = firstBufferLogged
        let rebuilds = noBufferRebuilds
        if current, !delivered { noBufferRebuilds += 1 }
        stateLock.unlock()
        guard current, !delivered else { return }

        guard rebuilds < Self.maxNoBufferRebuilds else {
            Log.audio.error("no audio from the microphone after a rebuild — failing the dictation now, not at key-up")
            onEngineDied?(Self.noAudioMessage)
            return
        }
        Log.audio.error("no audio \(waited, format: .fixed(precision: 1))s after start on \(AudioInputDevices.currentDefaultName() ?? "unknown", privacy: .public) [\(AudioDeviceQuery.transportDescription(), privacy: .public)] — rebuilding the capture graph")
        do {
            sessionDevice = AudioDeviceQuery.defaultInputDevice()
            guard try buildAndStartEngine(reason: "no-buffers") else { return }
            onDeviceChange?("Mic restarted — say that again")
            armFirstBufferWatchdog(generation: generation)
        } catch {
            guard canStartGraph else { return }
            Log.audio.error("AudioCaptureEngine: rebuild after no audio failed: \(error)")
            onEngineDied?(Self.noAudioMessage)
        }
    }

    // MARK: - Engine plumbing

    var canStartGraph: Bool { withStateLock { inputCutoff == nil } }

    private func startGraph(_ engine: AVAudioEngine) throws -> Bool {
        let transport = AudioDeviceQuery.transportDescription()
        let graph = withStateLock { graphGeneration }
        // Queue before start: even a buffer delivered inside start sees this graph's input.
        queue.async { [weak self] in self?.toneGate.replaceInput(transport: transport) }
        // Common to warm, cold and rebuilt graphs. Don't hold the lock across
        // hardware startup: a Stop during that call must still cut off input.
        guard canStartGraph else { return false }
        try engine.start()
        guard canStartGraph else { return false }
        guard transport.hasPrefix("bluetooth") else { return true }
        queue.asyncAfter(deadline: .now() + StartToneGate.cap) { [weak self] in
            guard let self else { return }
            let current = self.withStateLock { graph == self.graphGeneration && !self.stopped && self.inputCutoff == nil }
            if current, self.toneGate.timeout() { self.onToneReady?() }
        }
        return true
    }

    private func buildAndStartEngine(reason: String) throws -> Bool {
        guard canStartGraph else { return false }
        do {
            return try buildEngine(reason: reason, start: true)
        } catch CaptureError.deviceChanging(let detail) {
            // The default input moved while the graph was being built. It
            // settles within a few hundred milliseconds; one more try, on
            // whatever the default is now.
            Log.audio.warning("AudioCaptureEngine: input changed while building (\(detail, privacy: .public)) — retrying once")
            Thread.sleep(forTimeInterval: 0.25)
            guard canStartGraph else { return false }
            return try buildEngine(reason: reason + "-retry", start: true)
        }
    }

    /// AVFAudio raises an Objective-C exception, which Swift cannot catch and
    /// which aborts the app, when the input device changes between reading the
    /// hardware format and connecting the input (installing the tap, before the
    /// sink node). MEASURED 2026-09-28: switching
    /// the default input 40 times at 150 ms intervals crashed the app in
    /// `installTap` during `prewarm` (four crash reports that day from AirPods
    /// connecting, same stack). The exception becomes an error here.
    private static func catchingException(_ step: String, _ body: () -> Void) throws {
        do {
            try VQObjCException.perform(body)
        } catch {
            throw CaptureError.deviceChanging("\(step): \(error.localizedDescription)")
        }
    }

    /// True only if this graph started, never for prewarm or a cutoff.
    private func buildEngine(reason: String, start shouldStart: Bool) throws -> Bool {
        let t0 = DispatchTime.now()
        func ms(_ from: DispatchTime) -> Double {
            Double(DispatchTime.now().uptimeNanoseconds - from.uptimeNanoseconds) / 1_000_000
        }
        tearDownEngine()
        // A new graph starts a new timeline: the step from the old one is a
        // device change (gap marker), not a dropout to fill.
        let graph = withStateLock { () -> Int in
            capturedThrough = nil
            graphGeneration += 1
            return graphGeneration
        }

        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode

        // Tap at the hardware format; conversion to 16k mono happens on our queue.
        let hwFormat = input.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw CaptureError.noInputDevice
        }
        let converter = DictationInput(from: hwFormat, to: targetFormat)
        guard let converter else { throw CaptureError.converterUnavailable }
        self.converter = converter

        // A sink node gets every I/O buffer (512 frames, ~10.7 ms, measured on
        // macOS 27). An input tap clamps its buffer to at least 100 ms
        // whatever bufferSize asks for, which held the first audio back ~100 ms
        // and made stop() wait up to ~100 ms for the last of it.
        let sink = AVAudioSinkNode { [weak self] timestamp, frameCount, audio in
            self?.receive(audio, frames: frameCount, at: timestamp.pointee, format: hwFormat, graph: graph)
            return noErr
        }
        try Self.catchingException("connect sink") {
            engine.attach(sink)
            engine.connect(input, to: sink, format: hwFormat)
        }

        try Self.catchingException("prepare") { engine.prepare() }
        guard shouldStart else {
            Log.audio.info("AudioCaptureEngine: graph prepared in \(ms(t0), format: .fixed(precision: 1))ms (\(reason, privacy: .public), not started)")
            return false
        }
        var started = false
        var startError: Error?
        try Self.catchingException("start") {
            do { started = try self.startGraph(engine) } catch { startError = error }
        }
        if let startError { throw CaptureError.engineStart(String(describing: startError)) }
        guard started else { return false }

        observeConfigurationChanges(of: engine)
        Log.audio.info("AudioCaptureEngine: engine running (\(reason, privacy: .public); hw=\(Int(hwFormat.sampleRate))Hz/\(hwFormat.channelCount)ch, device=\(self.sessionDevice.map(String.init) ?? "default", privacy: .public))")
        return true
    }

    /// Observe THIS engine only. Rebuilding creates a new engine which posts its
    /// own configuration-change on start — observing all engines (object: nil)
    /// created an infinite rebuild loop that captured zero frames.
    private func observeConfigurationChanges(of engine: AVAudioEngine) {
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self, weak engine] _ in
            self?.handleConfigurationChange(of: engine)
        }
    }

    private func tearDownEngine() {
        // A stop() parked on the tail must never outlive the engine.
        resumeTailWaiter()
        // The discarded engine's own configuration change (stopping it) must
        // not rebuild the next graph.
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        if let engine {
            // Stopping can raise during a device change too; the engine is
            // being discarded either way.
            try? Self.catchingException("teardown") { engine.stop() }
            // Never deallocate an AVAudioEngine on the same turn a device
            // change lands: AVFAudio's IO unit dispatches its property listener
            // asynchronously and dereferences the unit after we free it
            // (SIGSEGV in AVAudioIOUnit::IOUnitPropertyListener, 2026-09-26).
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
                withExtendedLifetime(engine) {}
            }
        }
        engine = nil
        isPrewarmed = false
        prewarmedDevice = nil
        prewarmedFormat = nil
    }

    private func handleConfigurationChange(of changed: AVAudioEngine?) {
        stateLock.lock()
        let isStopped = stopped || inputCutoff != nil
        let frames = framesWritten
        stateLock.unlock()
        guard !isStopped else { return }

        // Rebuilds replace `engine` on the write queue, so it is read there.
        queue.async { [weak self] in
            guard let self else { return }
            // stop() may have completed while this rebuild was queued (audit L2).
            self.stateLock.lock()
            let stoppedNow = self.stopped || self.inputCutoff != nil
            self.stateLock.unlock()
            guard !stoppedNow else { return }
            // The notification means "the engine stopped because its
            // configuration changed". One from an engine already replaced, or
            // from ours while it still runs (spurious/self-induced), needs no
            // rebuild.
            guard let engine = self.engine, engine === changed, !engine.isRunning else {
                Log.audio.debug("AudioCaptureEngine: config-change from a replaced or running engine — ignored")
                return
            }
            self.rebuildCount += 1
            guard self.rebuildCount <= self.maxRebuildsPerSession else {
                Log.audio.error("AudioCaptureEngine: rebuild circuit breaker tripped (\(self.rebuildCount)) — leaving engine down; captured audio is preserved")
                self.onEngineDied?("Mic kept reconnecting")
                return
            }
            let seam = Double(frames) / self.targetFormat.sampleRate
            let newDefault = AudioDeviceQuery.defaultInputDevice()
            let changedDevice = newDefault != self.sessionDevice
            if changedDevice {
                // Mic switched mid-recording (AirPods connected/died): mark the seam,
                // continue on the new default, keep appending to the same CAF.
                self.sessionDevice = newDefault
                self.stateLock.lock()
                self.gapMarkers.append(seam)
                self.stateLock.unlock()
                Log.audio.warning("AudioCaptureEngine: input device changed at \(seam, format: .fixed(precision: 2))s — continuing on new default")
            } else {
                Log.audio.info("AudioCaptureEngine: config change on same device — rebuilding")
            }
            do {
                guard try self.buildAndStartEngine(reason: "config-change") else { return }
                if changedDevice { self.onDeviceChange?("Mic changed — kept recording") }
            } catch {
                guard self.canStartGraph else { return }
                Log.audio.error("AudioCaptureEngine: rebuild failed: \(error)")
                self.onEngineDied?("Mic disconnected")
            }
        }
    }

    // MARK: - Buffer path (I/O thread → write queue)

    /// Dropouts up to this long are filled with silence so the words on either
    /// side stay apart. Bluetooth can skip ~285 ms restarting in call mode.
    /// Longer ones are logged and left alone. The approach (50 ms tolerance,
    /// 500 ms limit) follows Hex, MIT licence, Copyright (c) 2026 Christopher
    /// Langton (github.com/anomalyco/hex, src/dictation.rs).
    static let gapTolerance: TimeInterval = 0.05
    static let maxPaddedGap: TimeInterval = 0.5

    /// The frames of silence to write for audio that should have started at
    /// `expected` but started at `actual` (host times in ns): none for a step
    /// within the tolerance or beyond the limit.
    static func paddingFrames(expected: UInt64, actual: UInt64, sampleRate: Double) -> Int {
        guard actual > expected else { return 0 }
        let gap = Double(actual - expected) / 1e9
        guard gap > gapTolerance, gap <= maxPaddedGap else { return 0 }
        return Int((gap * sampleRate).rounded())
    }

    /// A delayed buffer can straddle Stop. Keep complete input frames only,
    /// before resampling can mix later speech into the last output sample.
    static func framesBeforeStop(_ frames: AVAudioFrameCount, sampleRate: Double, capturedAt start: UInt64?,
                                 receivedAt receipt: UInt64, cutoff: UInt64) -> AVAudioFrameCount {
        guard let start else { return receipt < cutoff ? frames : 0 }
        guard start < cutoff else { return 0 }
        return AVAudioFrameCount(min(Double(frames), Double(cutoff - start) * sampleRate / 1e9))
    }

    /// Runs on the real-time I/O thread: copy the buffer and leave. Everything
    /// else happens on the write queue.
    private func receive(_ audio: UnsafePointer<AudioBufferList>, frames: AVAudioFrameCount,
                         at timestamp: AudioTimeStamp, format: AVAudioFormat, graph: Int) {
        let receipt = DispatchTime.now().uptimeNanoseconds
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audio))
        let destination = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        for (from, to) in zip(source, destination) {
            guard let fromData = from.mData, let toData = to.mData else { continue }
            memcpy(toData, fromData, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        let hostTime = timestamp.mFlags.contains(.hostTimeValid) ? Self.nanoseconds(fromHostTime: timestamp.mHostTime) : nil
        // AVAudioPCMBuffer is not Sendable. This copy is never touched again
        // here; only the write queue reads it from now on.
        nonisolated(unsafe) let copy = buffer
        queue.async { [weak self] in
            self?.ingest(copy, capturedAt: hostTime, receivedAt: receipt, graph: graph)
        }
    }

    /// Write queue.
    private func ingest(_ buffer: AVAudioPCMBuffer, capturedAt hostTime: UInt64?, receivedAt receipt: UInt64, graph: Int) {
        let hwRate = buffer.format.sampleRate
        let end = hostTime.map { $0 + UInt64(Double(buffer.frameLength) / hwRate * 1e9) }
        stateLock.lock()
        guard !stopped, graph == graphGeneration else { stateLock.unlock(); return }
        let previousEnd = capturedThrough
        capturedThrough = end
        let cutoff = inputCutoff
        stateLock.unlock()

        // Account for the whole buffer when draining, even when none of it
        // belongs in the recording. Only the prefix reaches either sink.
        defer {
            if let cutoff, (end ?? receipt) >= cutoff { resumeTailWaiter(for: cutoff) }
        }
        if let cutoff {
            let keep = Self.framesBeforeStop(buffer.frameLength, sampleRate: hwRate, capturedAt: hostTime,
                                             receivedAt: receipt, cutoff: cutoff)
            guard keep > 0 else { return }
            buffer.frameLength = keep
        }
        logFirstBufferIfNeeded(buffer)
        guard let converter, let writer else { return }
        let converted = converter.convert(buffer, meter: meterLevel)

        if let hostTime, let previousEnd {
            let padding = Self.paddingFrames(expected: previousEnd, actual: hostTime, sampleRate: targetFormat.sampleRate)
            if padding > 0, let silence = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(padding)) {
                silence.frameLength = AVAudioFrameCount(padding)
                if let samples = silence.int16ChannelData?[0] { samples.update(repeating: 0, count: padding) }
                Log.audio.warning("mic audio skipped \(Double(padding) / self.targetFormat.sampleRate * 1000, format: .fixed(precision: 0))ms on \(AudioDeviceQuery.transportDescription(), privacy: .public) — filled with silence")
                write(silence, with: writer)
            } else if hostTime > previousEnd, Double(hostTime - previousEnd) / 1e9 > Self.maxPaddedGap {
                Log.audio.warning("mic audio skipped \(Double(hostTime - previousEnd) / 1e6, format: .fixed(precision: 0))ms — too long to fill")
            }
        }

        if let converted { write(converted, with: writer) }
    }

    /// Write queue. Appends converted audio to the file.
    private func write(_ out: AVAudioPCMBuffer, with writer: CAFWriter) {
        recordWrittenPeak(out)
        do {
            try writer.write(out)
            stateLock.lock()
            framesWritten += Int64(out.frameLength)
            consecutiveWriteFailures = 0
            stateLock.unlock()
            if let onSamples, let samples = out.int16ChannelData?[0] {
                onSamples(Array(UnsafeBufferPointer(start: samples, count: Int(out.frameLength))))
            }
        } catch {
            Log.audio.error("AudioCaptureEngine: CAF write failed: \(error)")
            stateLock.lock()
            consecutiveWriteFailures += 1
            let shouldReport = consecutiveWriteFailures >= 15 && !writeFailureReported
            if shouldReport { writeFailureReported = true }
            stateLock.unlock()
            if shouldReport {
                onWriteFailure?() // sustained failure (F22)
            }
        }
    }

    /// Drives the waveform, and (for now) the peak the coordinator gates on.
    /// Write queue.
    ///
    /// This used to read `floatChannelData?[0]` and SILENTLY RETURN for anything
    /// else. Since `peakLevel` fed the discard gate, any format that wasn't
    /// Float32 — voice processing above all — would have left the peak at 0 and
    /// destroyed every recording as "silence". It now reads Int16 too and, when
    /// it genuinely cannot read a buffer, says so exactly once instead of
    /// pretending the room was quiet.
    private func meterLevel(of buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        let measured = Self.meanSquareRoot(of: buffer)
        if toneGate.receive(rms: measured) { onToneReady?() }
        guard let rms = measured else {
            reportMeteringBlind(buffer)
            return
        }
        // Compressive curve: quiet speech lands mid-range instead of hugging the
        // floor, loud speech saturates gracefully — the bars feel ALIVE.
        levelWindowFrames = Int(buffer.format.sampleRate / 10)
        guard let windowRMS = levelWindow.add(rms: rms, frames: Int(buffer.frameLength),
                                              windowFrames: levelWindowFrames) else { return }
        let level = AudioLevelCurve.level(fromRMS: windowRMS)
        stateLock.lock()
        peakLevel = max(peakLevel, level)
        meteringDidRun = true
        stateLock.unlock()
        onRMS?(windowRMS)
    }

    /// RMS of channel 0, whatever the sample format. Returns nil only when the
    /// buffer exposes neither Float32 nor Int16 channel data.
    static func meanSquareRoot(of buffer: AVAudioPCMBuffer) -> Float? {
        let count = vDSP_Length(buffer.frameLength)
        var rms: Float = 0
        if let floats = buffer.floatChannelData?[0] {
            vDSP_rmsqv(floats, 1, &rms, count)
            return rms
        }
        if let ints = buffer.int16ChannelData?[0] {
            var scratch = [Float](repeating: 0, count: Int(buffer.frameLength))
            vDSP_vflt16(ints, 1, &scratch, 1, count)
            var scale = Float(1.0 / 32_768.0)
            vDSP_vsmul(scratch, 1, &scale, &scratch, 1, count)
            vDSP_rmsqv(scratch, 1, &rms, count)
            return rms
        }
        return nil
    }

    private func reportMeteringBlind(_ buffer: AVAudioPCMBuffer) {
        stateLock.lock()
        let shouldLog = !meteringBlindReported
        meteringBlindReported = true
        stateLock.unlock()
        guard shouldLog else { return }
        Log.audio.error("level metering blind: unreadable buffer format \(buffer.format, privacy: .public) — falling back to the written-peak measurement")
    }

    /// The peak that cannot be blinded: `out` is always `targetFormat`.
    /// Write queue.
    private func recordWrittenPeak(_ out: AVAudioPCMBuffer) {
        guard out.frameLength > 0, let rms = Self.meanSquareRoot(of: out),
              let windowRMS = writtenWindow.add(rms: rms, frames: Int(out.frameLength),
                                                windowFrames: Int(targetFormat.sampleRate / 10)) else { return }
        noteWrittenPeak(windowRMS)
    }

    private func noteWrittenPeak(_ rms: Float) {
        let level = AudioLevelCurve.level(fromRMS: rms)
        stateLock.lock()
        writtenPeakLevel = max(writtenPeakLevel, level)
        writtenPeakDidRun = true
        stateLock.unlock()
    }

    /// Write queue, after the last buffer: at least 50 ms short of a full window
    /// still counts toward the peaks, or a short loud word could read as silence.
    private func flushLevelWindows() {
        if let rms = levelWindow.flush(minimumFrames: levelWindowFrames / 2) {
            let level = AudioLevelCurve.level(fromRMS: rms)
            stateLock.lock()
            peakLevel = max(peakLevel, level)
            meteringDidRun = true
            stateLock.unlock()
        }
        if let rms = writtenWindow.flush(minimumFrames: Int(targetFormat.sampleRate / 20)) { noteWrittenPeak(rms) }
    }

    static func nanoseconds(fromHostTime hostTime: UInt64) -> UInt64 {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return hostTime * UInt64(timebase.numer) / UInt64(timebase.denom)
    }

    /// Phase 0: the number that actually matters for capture latency, and the one
    /// the first-buffer watchdog is calibrated against.
    private func logFirstBufferIfNeeded(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        stateLock.lock()
        let shouldLog = !firstBufferLogged
        firstBufferLogged = true
        stateLock.unlock()
        guard shouldLog else { return }
        onFirstAudio?()
        guard let startedClock else { return }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - startedClock.uptimeNanoseconds) / 1_000_000
        let format = buffer.format
        Log.audio.info("first buffer: \(ms, format: .fixed(precision: 1))ms after start on \(AudioInputDevices.currentDefaultName() ?? "unknown", privacy: .public) [\(AudioDeviceQuery.transportDescription(), privacy: .public)] — input \(Int(format.sampleRate))Hz/\(format.channelCount)ch/\(format.commonFormat.rawValue)\(format.isInterleaved ? "/interleaved" : ""), \(buffer.frameLength) frames")
    }

    public enum CaptureError: Error, Equatable {
        case noInputDevice
        case converterUnavailable
        case engineStart(String)
        /// AVFAudio raised while the input device was changing.
        case deviceChanging(String)
    }
}

/// Write queue only. A timeout can waive the level threshold, never the first buffer.
enum StartToneGate {
    case firstBuffer, bluetooth, silent, finished

    static let cap: TimeInterval = 2.5
    private static let minimumRMS = Float(pow(10.0, -70.0 / 20))

    init(transport: String) {
        self = transport.hasPrefix("bluetooth") ? .bluetooth : .firstBuffer
    }

    mutating func replaceInput(transport: String) {
        if self != .finished { self = StartToneGate(transport: transport) }
    }

    mutating func receive(rms: Float?) -> Bool {
        guard self != .finished else { return false }
        if self != .firstBuffer, (rms ?? 0) < Self.minimumRMS {
            self = .silent
            return false
        }
        self = .finished
        return true
    }

    mutating func timeout() -> Bool {
        if self == .bluetooth { self = .firstBuffer }
        guard self == .silent else { return false }
        self = .finished
        return true
    }
}

/// RMS over fixed windows of audio fed in buffers of any size.
struct RMSWindow {
    private var sumOfSquares: Double = 0
    private var frames = 0

    /// Adds a buffer's RMS; returns the window's RMS once it holds `windowFrames`.
    mutating func add(rms: Float, frames count: Int, windowFrames: Int) -> Float? {
        sumOfSquares += Double(rms) * Double(rms) * Double(count)
        frames += count
        guard frames >= windowFrames else { return nil }
        return flush()
    }

    /// The RMS of whatever the window holds, then empties it. Nil below
    /// `minimumFrames`: RMS over a few milliseconds reads a click as loud.
    mutating func flush(minimumFrames: Int = 1) -> Float? {
        guard frames >= max(1, minimumFrames) else {
            sumOfSquares = 0
            frames = 0
            return nil
        }
        let rms = Float((sumOfSquares / Double(frames)).squareRoot())
        sumOfSquares = 0
        frames = 0
        return rms
    }
}
