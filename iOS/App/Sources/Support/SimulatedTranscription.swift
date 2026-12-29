#if DEBUG && targetEnvironment(simulator)
import Foundation
import VoiceIQCore

/// Debug Simulator builds only: answers a dictation with a fixed transcript
/// and written text instead of AssemblyAI, so the whole keyboard → app →
/// keyboard path, the draft included, runs with no API key. Set
/// `VOICEIQ_SIMULATED_TRANSCRIPT` to `heard|written|writing ms` at launch
/// (`SIMCTL_CHILD_VOICEIQ_SIMULATED_TRANSCRIPT=… xcrun simctl launch …`), with
/// `VOICEIQ_SIMULATED_MIC` for the recording.
struct SimulatedTranscription: TranscriptionServicing {
    let heard: String
    let written: String
    let writing: Duration

    static func make() -> SimulatedTranscription? {
        guard let value = ProcessInfo.processInfo.environment["VOICEIQ_SIMULATED_TRANSCRIPT"] else { return nil }
        let parts = value.components(separatedBy: "|")
        guard parts.count >= 2 else { return nil }
        let milliseconds = parts.count > 2 ? Int(parts[2]) ?? 900 : 900
        return SimulatedTranscription(heard: parts[0], written: parts[1], writing: .milliseconds(milliseconds))
    }

    func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        try await transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context, live: nil, onHeard: nil)
    }

    func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext,
                    live: LiveDictation?,
                    onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        await onHeard?(heard)
        try await Task.sleep(for: writing)
        return TranscriptionResult(rawTranscript: heard, cleanedTranscript: written, modelID: "simulated")
    }
}
#endif
