#if os(macOS)
import Darwin
import Foundation
import VoiceIQSpeech

/// Runs only in the embedded background application, never in the UI process.
public enum LocalSpeechHelperServer {
    public static func run() async {
        signal(SIGPIPE, SIG_IGN)
        let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        // Third-party diagnostic prints must not corrupt the reply pipe.
        dup2(STDERR_FILENO, STDOUT_FILENO)
        while true {
            do {
                let command = try await Task.detached {
                    try LocalSpeechWire.read(LocalSpeechCommand.self, from: .standardInput)
                }.value
                let reply = await handle(command)
                do {
                    try LocalSpeechWire.write(reply, to: output)
                } catch let error as CocoaError where error.code == .fileReadTooLarge {
                    // A very long meeting: say why instead of exiting with no reply.
                    try LocalSpeechWire.write(Self.tooLarge(reply), to: output)
                }
            } catch {
                exit(0)
            }
        }
    }

    private static func tooLarge(_ reply: LocalSpeechReply) -> LocalSpeechReply {
        .meetingFailed("The speaker data is larger than the helper's 8 MB reply limit.")
    }

    private static func handle(_ command: LocalSpeechCommand) async -> LocalSpeechReply {
        switch command {
        case .meeting(let request):
            do {
                let result = try await LocalMeetingJob.run(request)
                return .meeting(result)
            } catch {
                // The wrapped error too: FluidAudio's own error can hide Core ML's
                // message, which the app retries on (`FarSideSpeakers.failedPrediction`).
                let wrapped = String(describing: error)
                return .meetingFailed(wrapped == error.localizedDescription ? wrapped : "\(error.localizedDescription) (\(wrapped))")
            }
        }
    }
}
#endif
