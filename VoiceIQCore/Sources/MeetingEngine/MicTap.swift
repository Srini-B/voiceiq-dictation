#if os(macOS)
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import os

/// Records the call's input device, or the default input, to a 16 kHz mono CAF file.
///
/// Uses a Core Audio IOProc rather than AVAudioEngine: while `SystemAudioTap`'s
/// aggregate device is running, an AVAudioEngine input tap in this process
/// either miscounts frames or never fires (verified 2026-09-26). A direct
/// IOProc on the input device captures full length alongside the tap.
public final class MicTap: @unchecked Sendable {
    public enum MicError: Error { case coreAudio(OSStatus), format, noDevice }
    private let url: URL
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: true)!
    /// IO callbacks run on `ioQueue`; start/stop/device moves run on `control` so that
    /// `AudioDeviceStop` never waits on the queue it is called from.
    private let ioQueue = DispatchQueue(label: "io.blue.voiceiq.meeting.mic.io", qos: .userInitiated)
    private let control = DispatchQueue(label: "io.blue.voiceiq.meeting.mic.control")
    private var deviceID: AudioDeviceID = kAudioObjectUnknown
    private var procID: AudioDeviceIOProcID?
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var writer: CAFWriter?
    private var frames: Int64 = 0
    private var listening = false
    private lazy var defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.control.async { [weak self] in
            self?.invalidateMute()
            self?.moveToWantedDevice()
        }
    }
    private var formatAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                                          mScope: kAudioDevicePropertyScopeInput,
                                                          mElement: kAudioObjectPropertyElementMain)
    /// The same device can change format under the recording: AirPods switch
    /// to the headset profile when a call app opens the mic.
    private lazy var formatListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.control.async { [weak self] in self?.formatChanged() }
    }
    /// A failed move is retried this many times, half a second apart, so a
    /// device still settling does not leave the rest of the meeting silent.
    static let attachRetries = 5

    /// The input the call itself captures (a headset, a USB mic picked in the
    /// call app). Nil records the default input. Changed through `use(device:)`.
    private var preferred: AudioDeviceID?
    /// The call's input that failed every retry, and when. The call keeps
    /// reporting it, and each new try stops the default for the retries.
    private var failed: (device: AudioDeviceID, at: Date)?
    static let failedBackoff: TimeInterval = 60
    /// Bumped by each new move; a retry from an older move gives up, so it
    /// never tears down a mic that already recovered. On `control` only.
    private var moveGeneration = 0
    /// When the last buffer was written, and set across a device move to the
    /// time the old device stopped, so the gap is written as silence and the
    /// mic track stays aligned with the system track.
    private var lastBufferAt: TimeInterval = 0
    private var padFrom: TimeInterval?


    private let failure: MeetingWriteFailure

    private let source: CallSource?
    private let muteChanged: @MainActor @Sendable () -> Void
    private var session: MeetingInputMute?
    private var muteGeneration = 0

    init(url: URL, device: AudioDeviceID? = nil, failure: MeetingWriteFailure, source: CallSource?,
         muteChanged: @escaping @MainActor @Sendable () -> Void) {
        self.url = url; preferred = device; self.failure = failure
        self.source = source; self.muteChanged = muteChanged
    }
    public let sound = SoundClock()

    /// Writes silence in place of the mic while set, so the track keeps its
    /// length and stays aligned with the far side.
    private var muted: Bool {
        get { mute.withLock { $0 } }
        set { mute.withLock { $0 = newValue } }
    }
    private let mute = OSAllocatedUnfairLock(initialState: false)

    private var matchingInput: MeetingInputMute.Input? {
        guard deviceID != kAudioObjectUnknown, deviceID == Self.defaultInputDevice(),
              let uid = AudioInputDevices.uid(of: deviceID) else { return nil }
        if let source, let callInput = CallDetector.processes(for: source)?.inputDevice,
           callInput != deviceID { return nil }
        return .init(id: deviceID, uid: uid)
    }

    var muteState: MeetingMicMute { control.sync { session?.state ?? .live } }

    func setMuted(_ value: Bool, displayed: MeetingMicMute) -> MeetingMicMute {
        if value { muted = true }
        return control.sync {
            if value {
                muteGeneration += 1
                let generation = muteGeneration
                let session = MeetingInputMute(hardware: .coreAudio(queue: control)) { [weak self] in
                    guard let self, self.muteGeneration == generation, let session = self.session else { return }
                    session.propertyChanged(self.matchingInput)
                    self.muted = session.state.isMuted
                    if !self.muted { self.session = nil }
                    Task { @MainActor in self.muteChanged() }
                }
                self.session = session
                session.mute(matchingInput)
            } else {
                session?.unmute(matchingInput, displayed: displayed)
                if session?.state == .live { session = nil; muted = false }
            }
            return session?.state ?? .live
        }
    }

    private func invalidateMute() {
        guard let session, session.state != .differentInput else { return }
        session.routeChanged()
        Task { @MainActor in muteChanged() }
    }

    public func start() throws {
        writer = try CAFWriter(url: url, format: target); frames = 0
        lastBufferAt = ProcessInfo.processInfo.systemUptime; padFrom = nil
        do {
            try control.sync {
                do { try attach(to: wanted) }
                catch {
                    guard let device = preferred else { throw error }
                    failed = (device, Date()); preferred = nil; try attach(to: wanted)
                }
            }
        } catch {
            // A mic that never started leaves no open file behind.
            writer?.close(); writer = nil
            throw error
        }
        _ = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultInputAddress, control, deviceListener)
        listening = true
    }

    public func stop() -> Double {
        if listening {
            _ = AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultInputAddress, control, deviceListener)
            listening = false
        }
        control.sync { session = nil; detach(); writer?.close(); writer = nil }
        Log.meeting.notice("mic stopped: frames=\(self.frames)")
        return Double(frames) / target.sampleRate
    }

    private func attach(to device: AudioDeviceID) throws {
        guard device != kAudioObjectUnknown else { throw MicError.noDevice }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var stream = AudioStreamBasicDescription(), size = UInt32(MemoryLayout.size(ofValue: stream))
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &stream))
        // While a call app runs voice processing (WhatsApp, FaceTime), the
        // built-in mic reports 3 channels. AVAudioFormat needs a layout for
        // more than 2, and the converter's default map for them is silence.
        let channels = stream.mChannelsPerFrame
        let layout = channels > 2 ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels) : nil
        guard let input = layout.map({ AVAudioFormat(streamDescription: &stream, channelLayout: $0) }) ?? AVAudioFormat(streamDescription: &stream),
              let converter = AVAudioConverter(from: input, to: target) else { throw MicError.format }
        if channels > 2 { converter.channelMap = [0] }
        inputFormat = input; self.converter = converter; deviceID = device
        do {
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, device, ioQueue) { [weak self] _, inputData, _, _, _ in
                self?.consume(inputData)
            })
            try check(AudioDeviceStart(device, procID))
        } catch {
            // Leave nothing attached: the next attach would overwrite and leak
            // procID, and a stale deviceID makes a move look like a no-op.
            if let procID { _ = AudioDeviceDestroyIOProcID(device, procID) }
            procID = nil; deviceID = kAudioObjectUnknown; self.converter = nil; inputFormat = nil
            throw error
        }
        _ = AudioObjectAddPropertyListenerBlock(device, &formatAddress, control, formatListener)
        Log.meeting.notice("mic started on device \(device): \(input.description, privacy: .public)")
    }

    private func detach() {
        if deviceID != kAudioObjectUnknown {
            _ = AudioObjectRemovePropertyListenerBlock(deviceID, &formatAddress, control, formatListener)
        }
        if deviceID != kAudioObjectUnknown, let procID {
            _ = AudioDeviceStop(deviceID, procID)
            _ = AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        ioQueue.sync {} // drain any in-flight callback before dropping its state
        deviceID = kAudioObjectUnknown; procID = nil; converter = nil; inputFormat = nil
    }

    /// The call moved to another input (the user picked a different mic in the
    /// call app): record that one from now on.
    public func use(device: AudioDeviceID) {
        control.async { [weak self] in
            guard let self, self.preferred != device else { return }
            if device != self.deviceID { self.invalidateMute() }
            if let failed = self.failed, failed.device == device, Date().timeIntervalSince(failed.at) < Self.failedBackoff { return }
            self.preferred = device
            self.moveToWantedDevice()
        }
    }

    private var wanted: AudioDeviceID { preferred ?? Self.defaultInputDevice() }

    private func moveToWantedDevice(force: Bool = false, attempt: Int = 0, generation: Int? = nil) {
        guard writer != nil else { return }
        if let generation, generation != moveGeneration { return }
        let device = wanted
        guard force || device != deviceID else { return }
        // Only a move that will attach supersedes a pending retry.
        if generation == nil { moveGeneration += 1 }
        let current = moveGeneration
        let wasRunning = deviceID != kAudioObjectUnknown
        if device != deviceID { invalidateMute() }
        detach()
        // The callbacks are drained, so lastBufferAt is the old device's last write.
        if wasRunning, padFrom == nil { padFrom = lastBufferAt }
        do { try attach(to: device); Log.meeting.notice("mic moved to device \(device) (frames=\(self.frames))") }
        catch {
            Log.meeting.error("mic move failed (attempt \(attempt + 1)): \(String(describing: error), privacy: .public)")
            // The call's device went away (AirPods taken out): back to the default.
            if attempt >= Self.attachRetries, let device = preferred {
                failed = (device, Date()); preferred = nil; moveToWantedDevice(force: true); return
            }
            guard attempt < Self.attachRetries else { return }
            control.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.moveToWantedDevice(force: true, attempt: attempt + 1, generation: current)
            }
        }
    }

    private func formatChanged() {
        guard writer != nil, deviceID != kAudioObjectUnknown, let inputFormat else { return }
        var stream = AudioStreamBasicDescription(), size = UInt32(MemoryLayout.size(ofValue: stream))
        guard AudioObjectGetPropertyData(deviceID, &formatAddress, 0, nil, &size, &stream) == noErr,
              stream.mSampleRate != inputFormat.sampleRate || stream.mChannelsPerFrame != inputFormat.channelCount else { return }
        Log.meeting.notice("mic format changed to \(stream.mSampleRate) Hz, \(stream.mChannelsPerFrame) ch")
        moveToWantedDevice(force: true)
    }

    private func consume(_ list: UnsafePointer<AudioBufferList>) {
        // While another process or engine runs voice processing on this input,
        // each callback carries a second stream (8 ch becomes 8+8), and no
        // format change is announced. The first stream is the input's own; a
        // list of two did not fit the format, and the mic track lost those
        // buffers (#208; Mac mini probe, 7 Dec 2026).
        guard let inputFormat else { return }
        let expected = inputFormat.isInterleaved ? 1 : Int(inputFormat.channelCount)
        guard list.pointee.mNumberBuffers > expected else { return record(list, format: inputFormat) }
        // The buffer reads the list it was made from, so the copy outlives it.
        let own = AudioBufferList.allocate(maximumBuffers: expected)
        defer { free(own.unsafeMutablePointer) }
        for (index, buffer) in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).prefix(expected).enumerated() {
            own[index] = buffer
        }
        record(own.unsafePointer, format: inputFormat)
    }

    private func record(_ list: UnsafePointer<AudioBufferList>, format inputFormat: AVAudioFormat) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, bufferListNoCopy: list, deallocator: nil),
              let converter, let writer else { return }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * target.sampleRate / inputFormat.sampleRate))
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var supplied = false, error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied { outStatus.pointee = .noDataNow; return nil }
            supplied = true; outStatus.pointee = .haveData; return buffer
        }
        guard status != .error, output.frameLength > 0 else { return }
        if muted, let samples = output.int16ChannelData?[0] { samples.update(repeating: 0, count: Int(output.frameLength)) }
        let now = ProcessInfo.processInfo.systemUptime
        if let from = padFrom {
            padFrom = nil
            let gap = SystemTapWatch.gapFrames(lastBufferAt: from, now: now,
                                               bufferSeconds: Double(output.frameLength) / target.sampleRate,
                                               sampleRate: target.sampleRate)
            if gap > 0 { writeSilence(frames: gap, to: writer) }
        }
        lastBufferAt = now
        sound.hear(output)
        do { try writer.write(output); frames += Int64(output.frameLength) }
        catch { failure.report(error) }
    }

    private func writeSilence(frames count: Int, to writer: CAFWriter) {
        guard let gap = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(count)),
              let samples = gap.int16ChannelData?[0] else { return }
        gap.frameLength = AVAudioFrameCount(count)
        samples.update(repeating: 0, count: count)
        do { try writer.write(gap); frames += Int64(count) }
        catch { failure.report(error); return }
        Log.meeting.notice("mic track padded \(count) frames across a device move")
    }

    private static func defaultInputDevice() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : kAudioObjectUnknown
    }

    private func check(_ status: OSStatus) throws { if status != noErr { throw MicError.coreAudio(status) } }
}
#endif
