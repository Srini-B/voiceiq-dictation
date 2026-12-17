import Foundation

/// A dictation uploaded to AssemblyAI while it is recorded, so key-up waits
/// for only its last piece rather than the whole file. A 6 s clip's FLAC
/// took about 1.0 s to upload after key-up from Chennai (TCP slow start over
/// a 0.28 s round trip); streamed, the upload answers one round trip after
/// the last byte (measured 2026-12-07, activities/2026-12-07-dictation-speed.md).
///
/// The body is a WAV of the same 16 kHz mono PCM the recording writes, with
/// its sizes left unknown (0xFFFFFFFF), sent in chunks as the samples come.
/// The upload is free; the job bills the audio, which isn't trimmed of
/// silence as the FLAC is. Anything that goes wrong makes `finish` throw,
/// and the recording on disk is uploaded instead.
public final class RecordingUpload: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "io.blue.voiceiq.recording-upload")
    private let session: URLSession
    private let task: URLSessionUploadTask
    private let output: OutputStream
    /// Bytes not yet in the stream's buffer; touched on `queue` only.
    private var pending = Data()
    private var draining = false
    private var ending = false
    private var outcome: Result<String, Error>?
    private var waiters: [CheckedContinuation<String, Error>] = []

    init(apiKey: String, url: URL = AssemblyAIConfig.api.appendingPathComponent("v2/upload")) {
        var input: InputStream?
        var output: OutputStream?
        Stream.getBoundStreams(withBufferSize: 64 * 1024, inputStream: &input, outputStream: &output)
        self.output = output!
        self.output.open()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "Authorization")
        request.setValue(AssemblyAIClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 3_600
        // The session holds its delegate until it is invalidated; the
        // delegate holds this upload weakly, so an upload nobody finishes or
        // cancels still goes away (deinit) with its connection.
        let delegate = Delegate(body: input)
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        task = session.uploadTask(withStreamedRequest: request)
        delegate.owner = self
        task.resume()
        write(Self.wavHeader)
    }

    deinit {
        task.cancel()
        session.invalidateAndCancel()
        // Used only on `queue`, the stream's one writer.
        nonisolated(unsafe) let output = output
        queue.async { output.close() }
    }

    /// A WAV header for 16 kHz mono 16-bit PCM of unknown length.
    static let wavHeader: Data = {
        var header = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: Array("RIFF".utf8))
        put(UInt32.max)
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16))     // fmt chunk size
        put(UInt16(1))      // PCM
        put(UInt16(1))      // mono
        put(UInt32(16_000)) // sample rate
        put(UInt32(32_000)) // bytes per second
        put(UInt16(2))      // bytes per frame
        put(UInt16(16))     // bits per sample
        header.append(contentsOf: Array("data".utf8))
        put(UInt32.max)
        return header
    }()

    /// Samples as they are recorded. Called from the audio write queue.
    public func append(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        write(samples.withUnsafeBufferPointer { buffer in
            Data(bytes: buffer.baseAddress!, count: buffer.count * 2)
        })
    }

    /// Ends the body at key-up and returns the upload's `upload_url`.
    func finish(timeout: TimeInterval = 10) async throws -> String {
        queue.async { [weak self] in
            guard let self else { return }
            ending = true
            drain()
        }
        return try await AssemblyAIClient.withDeadline(seconds: timeout) { [self] in
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.lock()
                    if let outcome {
                        lock.unlock()
                        continuation.resume(with: outcome)
                    } else {
                        waiters.append(continuation)
                        lock.unlock()
                    }
                }
            } onCancel: { [self] in
                cancel()
            }
        }
    }

    /// Drops the upload: a cancelled dictation, or one that went another way.
    public func cancel() {
        resolve(.failure(CancellationError()))
    }

    private var resolved: Bool { lock.withLock { outcome != nil } }

    private func write(_ data: Data) {
        // Once the upload is over, failed or dropped, samples go nowhere.
        guard !resolved else { return }
        queue.async { [weak self] in
            guard let self, !ending else { return }
            pending.append(data)
            drain()
        }
    }

    /// Moves `pending` into the stream as its buffer frees up, then closes
    /// it once the dictation ended. Runs on `queue`.
    private func drain() {
        guard !draining, !resolved else { return }
        while !pending.isEmpty, output.hasSpaceAvailable {
            let written = pending.withUnsafeBytes { output.write($0.bindMemory(to: UInt8.self).baseAddress!, maxLength: pending.count) }
            guard written > 0 else {
                resolve(.failure(TranscriptionError.network("upload_stream")))
                return
            }
            pending.removeFirst(written)
        }
        if pending.isEmpty {
            if ending { output.close() }
            return
        }
        draining = true
        queue.asyncAfter(deadline: .now() + .milliseconds(20)) { [weak self] in
            guard let self else { return }
            draining = false
            drain()
        }
    }

    fileprivate func resolve(_ result: Result<String, Error>) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let waiting = waiters
        waiters = []
        lock.unlock()
        waiting.forEach { $0.resume(with: result) }
        guard case .failure = result else {
            session.finishTasksAndInvalidate()
            return
        }
        // A failed or dropped upload lets go of its connection and buffer now.
        task.cancel()
        session.invalidateAndCancel()
        // Used only on `queue`, the stream's one writer.
        nonisolated(unsafe) let output = output
        queue.async { [weak self] in
            self?.ending = true
            self?.pending = Data()
            output.close()
        }
    }

    /// The session's delegate: hands over the body once and reports the answer.
    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        weak var owner: RecordingUpload?
        private var body: InputStream?
        private var received = Data()

        init(body: InputStream?) {
            self.body = body
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void) {
            let stream = lock.withLock { () -> InputStream? in
                defer { body = nil }
                return body
            }
            guard let stream, owner != nil else {
                // The body can be read once; a second ask (a redirect, a
                // retried connection) fails the upload, and the recording
                // goes up instead.
                owner?.resolve(.failure(TranscriptionError.network("upload_retry")))
                task.cancel()
                completionHandler(nil)
                return
            }
            completionHandler(stream)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.withLock { received.append(data) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let owner else { return }
            if let error {
                owner.resolve(.failure(error))
                return
            }
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            let data = lock.withLock { received }
            guard status == 200,
                  let url = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["upload_url"] as? String
            else {
                owner.resolve(.failure(TranscriptionError.network("upload_\(status)")))
                return
            }
            owner.resolve(.success(url))
        }
    }
}

protocol DictationStream: Sendable {
    /// Nonblank interim or final text is evidence of speech, not necessarily ready to insert.
    var heardSpeech: Bool { get }
    func append(_ samples: [Int16])
    func observeStopPhrase(_ phrase: StopPhrase, _ body: @escaping @Sendable (VoiceStop) -> Void)
    func finish(timeout: TimeInterval) async throws -> String
    func cancel()
}

extension RealtimeTranscription: DictationStream {}

public final class LiveDictation: Sendable {
    let provider: CloudProvider
    let stream: (any DictationStream)?
    public let upload: RecordingUpload?
    let smart: Bool

    init(provider: CloudProvider, stream: any DictationStream, smart: Bool = false) {
        self.provider = provider
        self.stream = stream
        self.smart = smart
        upload = nil
    }

    init(upload: RecordingUpload) {
        provider = .assemblyAI
        stream = nil
        smart = false
        self.upload = upload
    }

    /// Samples as they are recorded. Called from the audio write queue.
    public func append(_ samples: [Int16]) {
        stream?.append(samples)
        upload?.append(samples)
    }

    /// Closes the stream (it bills while open) and drops the upload.
    public func cancel() {
        stream?.cancel()
        upload?.cancel()
    }
}
