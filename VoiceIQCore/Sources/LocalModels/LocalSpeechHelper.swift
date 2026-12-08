#if os(macOS)
import Darwin
import Foundation
import VoiceIQSpeech

/// Dictation sessions on the Mac run in the VoiceiQLocalSpeech helper, so the
/// app itself never links the inference runtime.
public enum LocalSpeechHelper {
    public static let makeSession: LocalSpeechSessionFactory = {
        LocalRemoteSession(audioURL: $1, model: $0, options: $2)
    }
}

actor LocalRemoteSession: LocalSpeechSession {
    private let id = UUID()
    private let audioURL: URL
    private let model: LocalSpeechModel
    private let options: LocalSpeechOptions
    private var stopped = false
    private var loading: Task<Bool, Never>?

    init(audioURL: URL, model: LocalSpeechModel, options: LocalSpeechOptions) {
        self.audioURL = audioURL
        self.model = model
        self.options = options
    }

    func load(from directory: URL) async -> Bool {
        guard !stopped else { return false }
        let task = Task {
            await LocalSpeechHelperClient.shared.load(id: id, model: model, directory: directory, audio: audioURL, options: options)
        }
        loading = task
        let loaded = await task.value
        loading = nil
        return loaded
    }

    func transcribe(framesWritten: Int64) async -> LocalSpeechOutput? {
        guard !stopped else { return nil }
        return await LocalSpeechHelperClient.shared.transcribe(id: id, frames: framesWritten)
    }

    func stop() async {
        stopped = true
        loading?.cancel()
        await LocalSpeechHelperClient.shared.cancel(id: id)
        _ = await loading?.value
    }
}

private actor LocalSpeechHelperClient {
    static let shared = LocalSpeechHelperClient()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var owner: UUID?

    func load(id: UUID, model: LocalSpeechModel, directory: URL, audio: URL, options: LocalSpeechOptions) async -> Bool {
        guard owner == nil, !Task.isCancelled else { return false }
        owner = id
        do {
            if process?.isRunning != true {
                terminate()
                let child = Process()
                child.executableURL = Bundle.main.bundleURL.appendingPathComponent(
                    "Contents/Helpers/VoiceiQLocalSpeech.app/Contents/MacOS/VoiceiQLocalSpeech")
                let commands = Pipe()
                let replies = Pipe()
                // An idle helper can exit between isRunning and the write.
                _ = fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                child.standardInput = commands
                child.standardOutput = replies
                child.standardError = FileHandle.standardError
                try child.run()
                commands.fileHandleForReading.closeFile()
                replies.fileHandleForWriting.closeFile()
                process = child
                input = commands.fileHandleForWriting
                output = replies.fileHandleForReading
            }
            guard case .ready = await exchange(.load(model: model, directory: directory, audio: audio, options: options), id: id, timeout: TimeoutPolicy.localLoad) else {
                cancel(id: id)
                return false
            }
            return true
        } catch {
            Log.transcription.notice("Local helper could not start; using cloud: \(error.localizedDescription, privacy: .public)")
            cancel(id: id)
            return false
        }
    }

    func transcribe(id: UUID, frames: Int64) async -> LocalSpeechOutput? {
        guard owner == id else { return nil }
        let reply = await exchange(.transcribe(frames: frames), id: id,
                                   timeout: TimeoutPolicy.localTranscribe(frames: frames))
        guard owner == id else { return nil }
        owner = nil
        guard case .transcript(let text) = reply else { terminate(); return nil }
        return text
    }

    func cancel(id: UUID) {
        guard owner == id else { return }
        owner = nil
        terminate()
    }

    private func exchange(_ command: LocalSpeechCommand, id: UUID, timeout: Double) async -> LocalSpeechReply? {
        guard owner == id, let input, let output else { return nil }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            self.cancel(id: id)
        }
        defer { deadline.cancel() }
        do {
            let reply = try await Task.detached {
                try LocalSpeechWire.write(command, to: input)
                return try LocalSpeechWire.read(LocalSpeechReply.self, from: output)
            }.value
            return owner == id ? reply : nil
        } catch {
            Log.transcription.notice("Local helper disconnected; using saved audio with cloud transcription")
            return nil
        }
    }

    private func terminate() {
        if let process, process.isRunning {
            // Core ML load/inference is not cooperatively cancellable. Exit is
            // also the barrier before model deletion is allowed to proceed.
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
        try? input?.close()
        try? output?.close()
        process = nil
        input = nil
        output = nil
    }
}
#endif
