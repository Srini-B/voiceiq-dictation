import XCTest
import VoiceIQBridge

/// When the iPhone keyboard stops typing drafts at a place, and when it
/// tries again.
final class DraftPlacesTests: XCTestCase {
    private let key = DraftPlaces.key(host: "com.apple.mobilesafari", traits: "web")
    private let start = Date(timeIntervalSince1970: 2_000_000_000)
    private let day: TimeInterval = 24 * 3600

    private func at(_ days: Double) -> Date { start.addingTimeInterval(days * day) }

    func testFailuresInTwoSessionsSkipDraftsButTwoInOneSessionDoNot() {
        var places = DraftPlaces()
        let first = UUID()
        places.noteFailure(key, session: first, now: at(0))
        places.noteFailure(key, session: first, now: at(0.01))
        XCTAssertFalse(places.skipsDrafts(key, now: at(0.02)), "one input session's failures are that field's")

        places.noteFailure(key, session: UUID(), now: at(1))
        XCTAssertTrue(places.skipsDrafts(key, now: at(1.01)))
        XCTAssertFalse(places.skipsDrafts(DraftPlaces.key(host: "com.apple.mobilesafari", traits: "native"), now: at(1.01)),
                       "another kind of field in the same app")
    }

    func testAfterADayOneDraftIsTriedAgainAndAnotherFailureSkipsAgain() {
        var places = DraftPlaces()
        places.noteFailure(key, session: UUID(), now: at(0))
        places.noteFailure(key, session: UUID(), now: at(1))
        XCTAssertTrue(places.skipsDrafts(key, now: at(1.99)))
        XCTAssertFalse(places.skipsDrafts(key, now: at(2.01)))

        places.noteFailure(key, session: UUID(), now: at(2.02))
        XCTAssertTrue(places.skipsDrafts(key, now: at(2.03)))
    }

    func testACleanSwapAfterFailuresEndsTheSkipping() {
        var places = DraftPlaces()
        places.noteFailure(key, session: UUID(), now: at(0))
        places.noteFailure(key, session: UUID(), now: at(0.5))
        places.noteClean(key, now: at(1.5))
        places.noteFailure(key, session: UUID(), now: at(2))
        XCTAssertFalse(places.skipsDrafts(key, now: at(2.01)), "the key covers fields that work")
    }

    /// A browser's page fields share one key: a clean swap on record keeps
    /// drafts on there however old it is and however many sessions fail.
    func testFailuresAfterACleanSwapNeverSkipHoweverOld() {
        var places = DraftPlaces()
        places.noteClean(key, now: at(0))
        for day in 100..<104 {
            places.noteFailure(key, session: UUID(), now: at(Double(day)))
        }
        XCTAssertFalse(places.skipsDrafts(key, now: at(104)))
    }

    func testTheOldestPlaceGoesPastTheCapAndTheRestSurviveEncoding() throws {
        var places = DraftPlaces()
        places.noteFailure(key, session: UUID(), now: at(0))
        places.noteFailure(key, session: UUID(), now: at(0.1))
        for index in 0..<DraftPlaces.cap {
            places.noteClean("app\(index)|traits", now: at(1 + Double(index) / 1000))
        }
        XCTAssertEqual(places.records.count, DraftPlaces.cap)
        XCTAssertNil(places.records[key])

        let suite = "DraftPlacesTests.\(UUID())"
        let store = SharedStore(defaults: UserDefaults(suiteName: suite))
        store.draftPlaces = places
        XCTAssertEqual(SharedStore(defaults: UserDefaults(suiteName: suite)).draftPlaces, places)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// A draft gets one kept report: a later keyboard's "left its field"
    /// doesn't follow the holding keyboard's report of where the text is.
    func testADraftIsReportedKeptOnce() {
        let suite = "DraftPlacesTests.\(UUID())"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = SharedStore(defaults: UserDefaults(suiteName: suite))
        let first = UUID(), second = UUID()
        store.reportKeptDrafts([first], reason: "the keyboard was dismissed", inField: true)
        store.reportKeptDrafts([first, second, second], reason: "the keyboard left its field", inField: false)
        XCTAssertEqual(store.keptDrafts.map(\.draftID), [first, second])
        XCTAssertEqual(store.keptDrafts.map(\.reason), ["the keyboard was dismissed", "the keyboard left its field"])
        XCTAssertEqual(store.keptDrafts.first?.isDraftInField, true)
    }
}
