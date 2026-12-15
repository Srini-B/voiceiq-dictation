import XCTest
@testable import VoiceIQCore

final class StopPhraseTests: XCTestCase {
    func testRecordingKeepsBetterSpellingUnlessItMissesTheCommand() throws {
        var context = DictationContext()
        let recording = "Send it to Marc. Finish now!"
        XCTAssertEqual(context.withoutStopPhrase(recording), recording)
        XCTAssertEqual(context.withoutStopPhrase("Finish now or wait?"), "Finish now or wait?")
        let phrase = try XCTUnwrap(StopPhrase("finish now"))
        context.voiceStop = VoiceStop(phrase: phrase, body: "Send it to Mark.")
        XCTAssertEqual(context.withoutStopPhrase(recording), "Send it to Marc.")
        XCTAssertEqual(context.withoutStopPhrase("Send it to Marc. Finnish now!"), "Send it to Mark.")
        XCTAssertEqual(context.withoutStopPhrase("Finish now!"), "Send it to Mark.")
    }

    func testOnlyTheLastWholePhraseIsRemoved() throws {
        let command = try XCTUnwrap(StopPhrase("  Finish now!"))
        XCTAssertNil(StopPhrase(" ... "))
        XCTAssertNil(command.removingSuffix(from: "Finish now or wait?"))
        XCTAssertNil(command.removingSuffix(from: "Refinish now"))
        XCTAssertEqual(command.removingSuffix(from: "Finish now or wait? FINISH, now…"), "Finish now or wait?")
        XCTAssertEqual(command.removingSuffix(from: "Finish—now!"), "")
        XCTAssertEqual(command.removingSuffix(from: "Hi 👋. Finish now. Finish now."), "Hi 👋. Finish now.")
    }
}
