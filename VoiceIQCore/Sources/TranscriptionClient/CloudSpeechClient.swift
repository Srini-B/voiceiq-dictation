import Foundation
import VoiceIQBridge

/// Why a key check failed, because "false" is not enough to act on.
/// Onboarding lets someone past a check it could not perform, and
/// hard-blocks a key the server rejected.
public enum KeyCheck: Equatable, Sendable {
    case valid
    /// The server answered, and the answer was no. Never advance on this.
    case rejected(String?)
    /// We never got an answer. Not the key's fault — let them continue.
    case unreachable
}

/// What meetings and the dictation writer need from a provider. Both
/// providers answer the same prompts (`PromptV1`, `MeetingNotesPrompt`,
/// `MeetingChat`) in the same shapes.
public protocol CloudSpeechClient: Actor {
    nonisolated var provider: CloudProvider { get }
    /// Seconds of speech in one meeting request (`MeetingTranscriber`); a
    /// longer meeting is linked across windows by reference clips.
    nonisolated var meetingWindowSpeech: Double { get }
    /// Most voices one request can tell apart, or nil for no published limit.
    nonisolated var speakersPerRequest: Int? { get }
    /// Word-timed words of a meeting window (FLAC, `seconds` long), with
    /// request-local speaker labels when `speakerLabels` is set.
    func transcribeSpeakers(audio: Data, seconds: Double, speakerLabels: Bool, deadline: TimeInterval) async throws -> [DiarizedWord]
    func write(prompt: String, model: String, deadline: TimeInterval) async throws -> (text: String, start: LineStart)
    func chat(system: String, turns: [(user: String, model: String)], question: String,
              model: String, deadline: TimeInterval, stage: UsageStage) async throws -> String
    /// One ask for notes JSON in `AssemblyAIClient.notesSchema`'s shape.
    func notesJSON(prompt: String, model: String, deadline: TimeInterval) async throws -> String
    func validateKey() async -> KeyCheck
}

extension AssemblyAIClient: CloudSpeechClient {
    public nonisolated var provider: CloudProvider { .assemblyAI }
    /// AssemblyAI takes files of up to 10 hours and tells voices apart better
    /// with more of each, so an hour of speech goes as one request.
    public nonisolated var meetingWindowSpeech: Double { 3600 }
    public nonisolated var speakersPerRequest: Int? { nil }
}

extension GeminiClient: CloudSpeechClient {
    public nonisolated var provider: CloudProvider { .gemini }
    /// ai.google.dev/gemini-api/docs/transcribe, "Speaker diarization" and
    /// "Limitations": labels cover up to 8 speakers on audio of 15 minutes or
    /// less; for longer audio, "split recordings into segments of 15 minutes
    /// or less". Ten minutes including gaps leaves five for up to 7 speakers'
    /// reference clips (20 s each plus at most 14 clip gaps and a separator).
    public nonisolated var meetingWindowSpeech: Double { 600 }
    public nonisolated var speakersPerRequest: Int? { 8 }

    public func transcribeSpeakers(audio: Data, seconds: Double, speakerLabels: Bool, deadline: TimeInterval) async throws -> [DiarizedWord] {
        try await transcribeWords(audio: audio, seconds: seconds, speakerLabels: speakerLabels, deadline: deadline)
    }
}

/// Both providers' clients, keyed from the Keychain on every call, so a key
/// saved or a provider picked in Settings applies to the next request.
public struct CloudClients: Sendable {
    public let assemblyAI: AssemblyAIClient
    public let gemini: GeminiClient

    public init(assemblyAI: AssemblyAIClient, gemini: GeminiClient) {
        self.assemblyAI = assemblyAI
        self.gemini = gemini
    }

    public static func keychain() -> CloudClients {
        CloudClients(assemblyAI: AssemblyAIClient(apiKey: { KeychainStore.loadAPIKey(for: .assemblyAI) }),
                     gemini: GeminiClient(apiKey: { KeychainStore.loadAPIKey(for: .gemini) }))
    }

    public subscript(provider: CloudProvider) -> any CloudSpeechClient {
        switch provider {
        case .assemblyAI: return assemblyAI
        case .gemini: return gemini
        }
    }

    /// The client of the provider Settings picks now.
    public var active: any CloudSpeechClient { self[SettingsStore().cloudProvider] }
}

public extension CloudSpeechClient {
    /// Notes JSON, with a 429 waited out here, up to `notesRateLimitTries`
    /// asks a minute or less apart: notes run in the background, and the
    /// meeting's own retry would come only minutes later. MEASURED
    /// 2026-11-28: a new gateway account answered 429 with Retry-After
    /// 21–35 s to notes for two meetings transcribed back to back.
    /// `deadline` covers every ask and wait together.
    func meetingNotesJSON(prompt: String, model: String, deadline: TimeInterval) async throws -> String {
        let end = Date().addingTimeInterval(deadline)
        var tries = 0
        while true {
            // A wake from sleep can pass the deadline during the wait.
            guard end.timeIntervalSinceNow > 0 else { throw TranscriptionError.timeout }
            do {
                return try await notesJSON(prompt: prompt, model: model, deadline: end.timeIntervalSinceNow)
            } catch TranscriptionError.rateLimitedTransient(let retryAfter) where tries + 1 < notesRateLimitTries {
                tries += 1
                let wait = min(retryAfter ?? 20, 60)
                // No time left to ask again after the wait.
                guard wait + 5 < end.timeIntervalSinceNow else { throw TranscriptionError.rateLimitedTransient(retryAfter: retryAfter) }
                Log.transcription.notice("notes rate limited; asking again in \(Int(wait), privacy: .public) s")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    nonisolated var notesRateLimitTries: Int { 4 }

    /// The notes for a prompt from `MeetingNotesPrompt`, asked once more when
    /// the reply is not notes JSON. MEASURED 2026-11-26: across 14 notes
    /// requests, gemini-3.8-flash twice wrote JSON the decoder refused, and
    /// each of those meetings ended without notes.
    /// Notes with no action items for a transcript that holds commitments are
    /// asked for once more with those lines quoted
    /// (`MeetingNotesPrompt.missingActions`), when a minute is left.
    /// `deadline` covers every ask together, so rate limits can't hold the
    /// meeting in "Making notes" for several deadlines.
    func meetingNotes(prompt: String, transcript: [TranscriptSegment], model: String,
                      deadline: TimeInterval) async throws -> MeetingNotes {
        let end = Date().addingTimeInterval(deadline)
        // Only label-shaped ones: an unlabelled import's id ("Transcript") is a word (Fable on #165).
        let labels = Set(transcript.map(\.speaker).filter { $0 != MeetingSpeaker.you }.map(MeetingSpeaker.defaultName)
            .filter { $0.wholeMatch(of: MeetingNotesPrompt.speakerLabel) != nil })
        let ask = { (prompt: String) in
            do {
                return try MeetingNotesPrompt.parse(try await self.meetingNotesJSON(
                    prompt: prompt, model: model, deadline: end.timeIntervalSinceNow), labels: labels, writingModel: model)
            } catch let error where error is DecodingError || (error as NSError).domain == NSCocoaErrorDomain {
                Log.transcription.info("notes reply was not notes JSON; asking again")
                return try MeetingNotesPrompt.parse(try await self.meetingNotesJSON(
                    prompt: prompt, model: model, deadline: end.timeIntervalSinceNow), labels: labels, writingModel: model)
            }
        }
        let notes = try await ask(prompt)
        guard end.timeIntervalSinceNow > 60,
              let missing = MeetingNotesPrompt.missingActions(notes, transcript: transcript) else { return notes }
        Log.transcription.info("notes had no action items for a transcript with commitments; asking again")
        guard let again = try? await ask(prompt + missing), !again.actions.isEmpty else { return notes }
        return again
    }
}
