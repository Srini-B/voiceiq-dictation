import UIKit
import XCTest

@MainActor
final class KeyboardLaunchTests: XCTestCase {
    private final class Keyboard: KeyboardViewController {
        var requests = 0
        var modelChecks = 0
        var wakes = 0

        override func requestLexicon() { requests += 1 }
        override func warmUpModel() { modelChecks += 1 }

        func interrupt(at wake: Int, with interrupt: @escaping (Keyboard) -> Void) {
            // A successful sleep can finish before the main actor handles its result.
            waitForWarmUp = { [weak self] _ in
                guard let self else { return }
                self.wakes += 1
                if self.wakes == wake { interrupt(self) }
            }
        }
    }

    func testDismissalAtFirstWakeSkipsSpelling() async {
        let keyboard = Keyboard()
        keyboard.loadViewIfNeeded()
        keyboard.interrupt(at: 1) { $0.viewWillDisappear(false) }
        keyboard.viewDidAppear(false)
        await keyboard.warmUp?.value
        XCTAssertEqual(keyboard.wakes, 1)
        XCTAssertEqual(keyboard.requests, 0)
        XCTAssertEqual(keyboard.modelChecks, 0)
    }

    func testReappearanceOnlyWarmsTheReplacement() async {
        let keyboard = Keyboard()
        keyboard.loadViewIfNeeded()
        keyboard.interrupt(at: 1) {
            $0.viewWillDisappear(false)
            $0.viewDidAppear(false)
        }
        keyboard.viewDidAppear(false)
        let first = keyboard.warmUp
        await first?.value
        await keyboard.warmUp?.value
        XCTAssertEqual(keyboard.wakes, 3)
        XCTAssertEqual(keyboard.requests, 1)
        XCTAssertEqual(keyboard.modelChecks, 1)
        keyboard.viewWillDisappear(false)
    }

    func testMemoryWarningAtSecondWakeSkipsModel() async {
        let keyboard = Keyboard()
        keyboard.loadViewIfNeeded()
        keyboard.interrupt(at: 2) { $0.didReceiveMemoryWarning() }
        keyboard.viewDidAppear(false)
        await keyboard.warmUp?.value
        XCTAssertEqual(keyboard.wakes, 2)
        XCTAssertEqual(keyboard.requests, 1)
        XCTAssertEqual(keyboard.modelChecks, 0)
        keyboard.viewWillDisappear(false)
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
