import Foundation

/// One saved meeting mix to transcribe on device: the selected Fluid Speech
/// model for the words, pyannote community-1 for who spoke when. Without a
/// diarizer the words come back unlabelled (one speaker): a call's mic track,
/// which is all the owner's. Without a speech model only the speaker
/// stretches come back, for words heard in the cloud.
public struct LocalMeetingRequest: Codable, Sendable {
    public var speechDirectory: URL?
    public var diarizerDirectory: URL?
    /// 16 kHz mono, the whole meeting on one timeline.
    public var audio: URL
    /// Run the speaker model on the CPU alone: the retry after Core ML failed
    /// a prediction on the Neural Engine or GPU (`FarSideSpeakers.retrying`).
    public var cpuOnly: Bool?
    public init(speechDirectory: URL?, diarizerDirectory: URL?, audio: URL, cpuOnly: Bool? = nil) {
        self.speechDirectory = speechDirectory
        self.diarizerDirectory = diarizerDirectory
        self.audio = audio
        self.cpuOnly = cpuOnly
    }
}

/// The embedding model, independent of the model that finds speaker turns.
/// Untagged caches and synced meetings always mean the original WeSpeaker export.
public enum VoiceEmbeddingModel {
    public static let original = "wespeaker@df2625ac79a7ac6b65ad868fee6d80f320da4232"
    public static let current = original
}

/// Words and speaker stretches on the mix's timeline, in seconds. The two
/// lists come from different models and are joined by time afterwards.
public struct LocalMeetingResult: Codable, Sendable, Equatable {
    public struct Word: Codable, Sendable, Equatable {
        public var text: String
        public var start: Double
        public var end: Double
        public init(text: String, start: Double, end: Double) {
            self.text = text; self.start = start; self.end = end
        }
    }
    public struct Segment: Codable, Sendable, Equatable {
        /// Diarizer slot from 0, in order of first appearance. The count of
        /// speakers has no fixed limit.
        public var speaker: Int
        public var start: Double
        public var end: Double
        public init(speaker: Int, start: Double, end: Double) {
            self.speaker = speaker; self.start = start; self.end = end
        }
    }
    /// One diarizer slot's voice: the unit-length mean of its chunk
    /// embeddings (WeSpeaker, 256 values), and how many chunks made it.
    public struct Voice: Codable, Sendable, Equatable {
        public var speaker: Int
        public var embedding: [Float]
        public var chunks: Int
        public let modelVersion: String?
        public init(speaker: Int, embedding: [Float], chunks: Int) {
            self.speaker = speaker; self.embedding = embedding; self.chunks = chunks
            self.modelVersion = VoiceEmbeddingModel.current
        }
        public var isCurrent: Bool { (modelVersion ?? VoiceEmbeddingModel.original) == VoiceEmbeddingModel.current }
    }
    public var words: [Word]
    public var segments: [Segment]
    /// Nil from a helper that predates voices, or with no diarizer.
    public var voices: [Voice]?
    public init(words: [Word], segments: [Segment], voices: [Voice]? = nil) {
        self.words = words
        self.segments = segments
        self.voices = voices
    }
}

public typealias LocalMeetingRunner = @Sendable (LocalMeetingRequest) async throws -> LocalMeetingResult
