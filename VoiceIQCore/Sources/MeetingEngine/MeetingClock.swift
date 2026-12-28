import AVFoundation
import os

/// Both taps use the input's host timestamp, not the time its callback runs.
/// A queued buffer can arrive after Resume with speech from inside the pause.
final class MeetingClock: Sendable {
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    static func inputTime(_ timestamp: AudioTimeStamp) -> Double? {
        guard timestamp.mFlags.contains(.hostTimeValid) else { return nil }
        return AVAudioTime.seconds(forHostTime: timestamp.mHostTime)
    }

    struct State: Sendable {
        var origin: Double?
        var pausedAt: Double?
        var resumedAt: Double?

        func elapsed(at time: Double) -> Double {
            guard let origin else { return 0 }
            return max(0, (pausedAt ?? time) - origin)
        }
    }

    private let state: OSAllocatedUnfairLock<State>
    init(start: Double? = nil) {
        state = OSAllocatedUnfairLock(initialState: State(origin: start))
    }

    var snapshot: State { state.withLock { $0 } }

    /// A mic callback may beat the return from device startup. Whichever
    /// arrives first starts the clock, once, even across route changes.
    @discardableResult
    func captureStarted(at time: Double? = nil) -> State {
        state.withLock { clock in
            if clock.origin == nil {
                // A first buffer delivered while paused is discarded, no
                // matter when it was sampled. Start at the next Resume.
                clock.origin = clock.pausedAt ?? max(time ?? Self.now, clock.resumedAt ?? 0)
            }
            return clock
        }
    }

    func setPaused(_ paused: Bool, at now: Double = MeetingClock.now) {
        state.withLock { clock in
            if paused, clock.pausedAt == nil {
                clock.pausedAt = now
            } else if !paused, let start = clock.pausedAt {
                clock.origin? += now - start
                clock.pausedAt = nil
                clock.resumedAt = now
            }
        }
    }

    /// One per serial input queue. Trim before downmixing or resampling so
    /// even the converter's filter history never contains paused samples.
    struct Track {
        private var lastResume: Double?
        private(set) var waitingForBuffer = true

        // Fill only missing active frames, never the pause or audio already
        // written by a previous input on the same track.
        private mutating func padding(at time: Double, clock: State, written: Int64) -> Int {
            waitingForBuffer = false
            return max(0, Int((clock.elapsed(at: time) * 16_000).rounded()) - Int(written))
        }

        mutating func accept(_ input: AVAudioPCMBuffer, at start: Double?, clock: State,
                             written: Int64) -> (audio: AVAudioPCMBuffer, padding: Int?)? {
            guard clock.pausedAt == nil, input.frameLength > 0 else { return nil }
            guard let resume = clock.resumedAt else {
                #if os(macOS)
                // Both inputs start independently. A replacement mic also
                // starts a fresh Track, but continues the same file.
                if waitingForBuffer {
                    let time = start ?? (MeetingClock.now - Double(input.frameLength) / input.format.sampleRate)
                    guard time.isFinite else { return nil }
                    return (input, padding(at: time, clock: clock, written: written))
                }
                #endif
                return (input, nil)
            }
            guard let start, start.isFinite else { return nil }
            let format = input.format
            let skip = max(0, ((resume - start) * format.sampleRate).rounded(.up))
            guard skip < Double(input.frameLength) else { return nil }
            let audio: AVAudioPCMBuffer
            if skip > 0 {
                let length = input.frameLength - AVAudioFrameCount(skip)
                guard let tail = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { return nil }
                tail.frameLength = length
                let offset = Int(skip) * Int(format.streamDescription.pointee.mBytesPerFrame)
                for (source, destination) in zip(UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList),
                                                 UnsafeMutableAudioBufferListPointer(tail.mutableAudioBufferList)) {
                    guard let src = source.mData, let dst = destination.mData else { return nil }
                    memcpy(dst, src.advanced(by: offset), Int(destination.mDataByteSize))
                }
                audio = tail
            } else { audio = input }
            guard resume != lastResume else { return (audio, nil) }
            lastResume = resume
            return (audio, padding(at: max(start, resume), clock: clock, written: written))
        }
    }
}

extension CAFWriter {
    func padMeeting(frames: Int, format: AVAudioFormat, written: inout Int64) throws {
        guard frames > 0 else { return }
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
              let samples = silence.int16ChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        samples.update(repeating: 0, count: 16_000)
        var remaining = frames
        while remaining > 0 {
            silence.frameLength = AVAudioFrameCount(min(remaining, 16_000))
            try write(silence)
            written += Int64(silence.frameLength)
            remaining -= Int(silence.frameLength)
        }
    }
}
