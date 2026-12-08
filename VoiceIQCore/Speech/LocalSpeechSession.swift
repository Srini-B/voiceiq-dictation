import Foundation

public struct LocalSpeechOptions: Codable, Sendable {
    public struct Term: Codable, Sendable {
        public let text: String
        public let aliases: [String]
        public init(text: String, aliases: [String] = []) {
            self.text = text
            self.aliases = aliases
        }
    }
    /// Dictionary terms. Number formatting leaves them as written.
    public var vocabulary: [Term]
    /// Locale code of the dictation language. English turns on number formatting.
    public var language: String
    public init(vocabulary: [Term] = [], language: String = "en-US") {
        self.vocabulary = vocabulary
        self.language = language
    }
}

public struct LocalSpeechOutput: Codable, Sendable, Equatable {
    public let original: String
    public let normalized: String
    public init(original: String, normalized: String) {
        self.original = original
        self.normalized = normalized
    }
}

public protocol LocalSpeechSession: Actor {
    /// False when the model did not load; `transcribe` then returns nil.
    @discardableResult
    func load(from directory: URL) async -> Bool
    func transcribe(framesWritten: Int64) async -> LocalSpeechOutput?
    func stop() async
}

public typealias LocalSpeechSessionFactory = @Sendable (LocalSpeechModel, URL, LocalSpeechOptions) -> any LocalSpeechSession
