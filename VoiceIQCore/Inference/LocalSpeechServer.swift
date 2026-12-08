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
        let lifetime = HelperLifetime()
        while true {
            do {
                let command = try await Task.detached {
                    try LocalSpeechWire.read(LocalSpeechCommand.self, from: .standardInput)
                }.value
                let reply = await lifetime.handle(command)
                do {
                    try LocalSpeechWire.write(reply, to: output)
                } catch let error as CocoaError where error.code == .fileReadTooLarge {
                    // A very long meeting: say why instead of exiting with no reply.
                    try LocalSpeechWire.write(Self.tooLarge(reply), to: output)
                }
            } catch {
                // EOF also covers host termination. A model still loaded
                // must be freed first: ggml's Metal teardown at exit aborts
                // while a model's buffers are alive.
                await lifetime.shutdown()
                exit(0)
            }
        }
    }

    private static func tooLarge(_ reply: LocalSpeechReply) -> LocalSpeechReply {
        .meetingFailed("The meeting's transcript is larger than the helper's 8 MB reply limit.")
    }
}

private actor HelperLifetime {
    private var session: (any LocalSpeechSession)?
    private var idleExit: Task<Void, Never>?

    func shutdown() async {
        await session?.stop()
        session = nil
    }

    func handle(_ command: LocalSpeechCommand) async -> LocalSpeechReply {
        idleExit?.cancel()
        idleExit = nil
        switch command {
        case .load(let model, let directory, let audio, let options):
            await session?.stop()
            let next = LocalSpeechInference.makeSession(model, audio, options)
            session = next
            guard await next.load(from: directory) else {
                await next.stop()
                session = nil
                return .loadFailed
            }
            return .ready
        case .transcribe(let frames):
            let output = await session?.transcribe(framesWritten: frames)
            await session?.stop()
            session = nil
            idleExit = Task {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                // A command that arrived as the sleep ended cancelled this.
                guard !Task.isCancelled else { return }
                exit(0)
            }
            return .transcript(output)
        case .meeting(let request):
            await session?.stop()
            session = nil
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
