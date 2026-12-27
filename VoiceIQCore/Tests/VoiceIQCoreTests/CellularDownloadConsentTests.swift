import XCTest
@testable import VoiceIQCore

final class CellularDownloadConsentTests: XCTestCase {
    func testWiFiStartsWithoutAskingAndCarriesOnOverCellular() {
        var consent = CellularDownloadConsent()
        XCTAssertEqual(consent.tap("speakers", on: .wifi), .start)
        // Retry after the download moved to cellular and dropped.
        XCTAssertEqual(consent.tap("speakers", on: .cellular), .start)
    }

    func testCellularAsksOnceForADownload() {
        var consent = CellularDownloadConsent()
        XCTAssertEqual(consent.tap("speakers", on: .cellular), .ask)
        consent.confirm("speakers")
        XCTAssertEqual(consent.tap("speakers", on: .cellular), .start)
        XCTAssertEqual(consent.tap("speakers", on: .offline), .start)
        // Another model's download is its own decision.
        XCTAssertEqual(consent.tap("typing", on: .cellular), .ask)
    }

    func testAnOfflineTapStartsNothingAndLaterCellularStillAsks() {
        var consent = CellularDownloadConsent()
        XCTAssertEqual(consent.tap("speakers", on: .offline), .offline)
        XCTAssertEqual(consent.tap("speakers", on: .cellular), .ask)
    }

    /// Before the network monitor's first update, a tap asks rather than refusing as offline.
    func testAnUnknownNetworkAsks() {
        var consent = CellularDownloadConsent()
        XCTAssertEqual(consent.tap("speakers", on: .unknown), .ask)
    }

    func testANewDownloadAsksAgain() {
        var consent = CellularDownloadConsent()
        _ = consent.tap("speakers", on: .wifi)
        consent.end("speakers")
        XCTAssertEqual(consent.tap("speakers", on: .cellular), .ask)
    }

    func testCellularMeansACellularOrExpensivePath() {
        typealias Network = CellularDownloadConsent.Network
        XCTAssertEqual(Network(satisfied: true, cellular: true, expensive: true), .cellular)
        XCTAssertEqual(Network(satisfied: true, cellular: false, expensive: true), .cellular)
        XCTAssertEqual(Network(satisfied: true, cellular: false, expensive: false), .wifi)
        XCTAssertEqual(Network(satisfied: false, cellular: true, expensive: true), .offline)
    }
}
