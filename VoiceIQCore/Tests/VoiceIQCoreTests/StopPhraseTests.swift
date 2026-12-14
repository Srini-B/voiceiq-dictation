import XCTest
@testable import VoiceIQCore

final class StopPhraseTests: XCTestCase {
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
