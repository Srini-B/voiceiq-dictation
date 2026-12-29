import Foundation
import VoiceIQCore

/// Signed test-mode runs exercise the real insertion path, including the
/// destination, without sending audio or field context to a provider.
actor ScriptedDictation: TranscriptionServicing {
    private struct Turn: Decodable {
        let heard: String
        let written: String
        let milliseconds: Int
    }
    private var turns: [Turn] = []

    static func make() -> ScriptedDictation? {
        guard CloudSync.isDisabledForTests, let root = FileLayout.testDataFolder,
              UserDefaults.standard.bool(forKey: "DebugScriptedDictation") else { return nil }
        return ScriptedDictation(root: root)
    }

    private init(root: URL) {
        let url = root.appendingPathComponent("dictations.json")
        if let data = try? Data(contentsOf: url) {
            turns = (try? JSONDecoder().decode([Turn].self, from: data)) ?? []
        }
    }

    func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        // Recovery and retries must never consume another turn.
        throw TranscriptionError.badRequest("No scripted retry")
    }

    func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext, live: LiveDictation?,
                    onHeard: (@MainActor @Sendable (String) -> Void)?) async throws -> TranscriptionResult {
        guard !turns.isEmpty else { throw TranscriptionError.badRequest("Missing scripted dictation") }
        let turn = turns.removeFirst()
        await onHeard?(turn.heard)
        try await Task.sleep(for: .milliseconds(turn.milliseconds))
        guard !turn.written.isEmpty else { throw TranscriptionError.emptyTranscript }
        return TranscriptionResult(rawTranscript: turn.heard, cleanedTranscript: turn.written, modelID: "scripted")
    }
}
