import Foundation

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
    let stream: any DictationStream
    let smart: Bool

    init(provider: CloudProvider, stream: any DictationStream, smart: Bool = false) {
        self.provider = provider
        self.stream = stream
        self.smart = smart
    }

    /// Samples as they are recorded. Called from the audio write queue.
    public func append(_ samples: [Int16]) {
        stream.append(samples)
    }

    /// Closes the stream (it bills while open).
    public func cancel() {
        stream.cancel()
    }
}
