#if os(macOS)
import XCTest
@testable import VoiceIQCore

final class NeutralVoiceTests: XCTestCase {
    func testQuantitiesKeepTheirCurrencyAndDecimalPoint() {
        let raw = "I'll pay $12.50 tomorrow."
        XCTAssertTrue(ValidationGate.preservesNeutralContent("I will pay $12.50 tomorrow.", transcript: raw))
        XCTAssertFalse(ValidationGate.preservesNeutralContent("I will pay €12.50 tomorrow.", transcript: raw))
        XCTAssertFalse(ValidationGate.preservesNeutralContent("I will pay $12,50 tomorrow.", transcript: raw))
    }

    func testWriterRequestAndFallback() async throws {
        let raw = "I'm gonna ask Ada not to send 42 crates."
        let legacy = [PromptV1.rules, PromptV1.examples, PromptV1.layoutReminder,
                      PromptV1.transcriptSection(raw), PromptV1.answerFormat].joined(separator: "\n\n")
        XCTAssertTrue(PromptV1.dictationPrompt(neutralVoice: false, transcript: raw).utf8.elementsEqual(legacy.utf8))
        let settings = SettingsStore()
        let old = UserDefaults.standard.object(forKey: "neutralVoice")
        defer { UserDefaults.standard.set(old, forKey: "neutralVoice") }
        UserDefaults.standard.removeObject(forKey: "neutralVoice")
        XCTAssertFalse(settings.neutralVoice)
        let service = CloudTranscriptionService(clients: .keyless)
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "assemblyai")
        let expected = service.dictationPrompt(context: DictationContext(), transcript: raw)
        for enabled in [false, true, false] {
            settings.setNeutralVoice(enabled)
            let answer = "I am going to ask Ada not to send 42 crates."
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { prompt, _, _ in
                    if enabled {
                        XCTAssertTrue(prompt.contains("NEUTRAL VOICE"))
                        XCTAssertTrue(prompt.contains("Never translate"))
                    } else {
                        XCTAssertTrue(prompt.utf8.elementsEqual(expected.utf8))
                    }
                    return (answer, .sameLine)
                }
            }
            XCTAssertEqual(result.cleanedTranscript, answer)
        }
        settings.setNeutralVoice(true)
        for unsafe in ["I'm gonna ask Ada to send 42 crates.", "I'm gonna ask Ada not to send 24 crates.",
                       "I'm gonna ask not to send 42 crates.", "Je vais demander à Ada."] {
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (unsafe, .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
            XCTAssertTrue(result.cleanedTranscript.contains("Ada not to send 42 crates"))
        }
    }
}
#endif
