import UIKit
import XCTest

@MainActor
final class KeyboardLaunchTests: XCTestCase {
    private final class Keyboard: KeyboardViewController {
        var requests = 0
        override func requestLexicon() { requests += 1 }
    }

    func testLexiconWaitsForVisibleKeysAndIsRequestedOnce() async throws {
        let keyboard = Keyboard()
        keyboard.loadViewIfNeeded()
        XCTAssertEqual(keyboard.requests, 0)
        keyboard.viewDidAppear(false)
        XCTAssertEqual(keyboard.requests, 0)
        keyboard.viewWillDisappear(false)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(keyboard.requests, 0)

        keyboard.viewDidAppear(false)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(keyboard.requests, 1)
        keyboard.viewWillDisappear(false)
        keyboard.viewDidAppear(false)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(keyboard.requests, 1)
        keyboard.viewWillDisappear(false)
    }
}
