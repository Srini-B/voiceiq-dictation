#if os(macOS)
import AVFoundation
import Darwin
import Foundation
import os
import VoiceIQSpeech

/// Isolates each speaker analysis in a process that can be cancelled safely.
public enum LocalMeetingHelper {
    enum Failure: LocalizedError {
        case helper(String)
        case timedOut
        case disconnected

        var errorDescription: String? {
            switch self {
            case .helper(let reason): return reason
            case .timedOut: return "Speaker analysis took too long."
            case .disconnected: return "The speaker analysis helper stopped."
            }
        }
    }

    public static let run: LocalMeetingRunner = { request in try await identify(request) }

    static func identify(_ request: LocalMeetingRequest) async throws -> LocalMeetingResult {
        let duration = (try? AVAudioFile(forReading: request.audio)).map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
        let reply = try await oneShot(.meeting(request), timeout: TimeoutPolicy.localMeeting(audioSeconds: duration))
        switch reply {
        case .meeting(let result): return result
        case .meetingFailed(let reason): throw Failure.helper(reason)
        }
    }

    /// Sends one command to a helper started for it alone and kills the
    /// helper after the reply, so everything it loaded goes with it.
    static func oneShot(_ command: LocalSpeechCommand, timeout: TimeInterval) async throws -> LocalSpeechReply {
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/Helpers/VoiceiQLocalSpeech.app/Contents/MacOS/VoiceiQLocalSpeech")
        let commands = Pipe(), replies = Pipe()
        _ = fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = commands
        process.standardOutput = replies
        process.standardError = FileHandle.standardError
        try process.run()
        commands.fileHandleForReading.closeFile()
        replies.fileHandleForWriting.closeFile()
        let input = commands.fileHandleForWriting, output = replies.fileHandleForReading
        let end: @Sendable () -> Void = {
            // Core ML work is not cooperatively cancellable; the kill is the stop.
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try? input.close()
            try? output.close()
        }
        defer { end() }
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            timedOut.withLock { $0 = true }
            end()
        }
        defer { deadline.cancel() }
        do {
            return try await withTaskCancellationHandler {
                try await Task.detached {
                    try LocalSpeechWire.write(command, to: input)
                    return try LocalSpeechWire.read(LocalSpeechReply.self, from: output)
                }.value
            } onCancel: { end() }
        } catch {
            throw timedOut.withLock { $0 } ? Failure.timedOut : Failure.disconnected
        }
    }
}
#endif
