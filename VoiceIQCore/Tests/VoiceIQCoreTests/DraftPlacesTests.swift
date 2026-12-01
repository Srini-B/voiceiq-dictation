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

    func testAfterSevenDaysOneDraftIsTriedAgainAndAnotherFailureSkipsAgain() {
        var places = DraftPlaces()
        places.noteFailure(key, session: UUID(), now: at(0))
        places.noteFailure(key, session: UUID(), now: at(1))
        XCTAssertTrue(places.skipsDrafts(key, now: at(7.9)))
        XCTAssertFalse(places.skipsDrafts(key, now: at(8.01)))

        places.noteFailure(key, session: UUID(), now: at(8.02))
        XCTAssertTrue(places.skipsDrafts(key, now: at(8.03)))
    }

    func testACleanSwapAfterFailuresEndsTheSkipping() {
        var places = DraftPlaces()
        places.noteFailure(key, session: UUID(), now: at(0))
        places.noteFailure(key, session: UUID(), now: at(1))
        places.noteClean(key, now: at(8.5))
        places.noteFailure(key, session: UUID(), now: at(9))
        XCTAssertFalse(places.skipsDrafts(key, now: at(9.01)), "the key covers fields that work")
    }

    func testFailuresLongAfterACleanSwapSkipAgain() {
        var places = DraftPlaces()
        places.noteClean(key, now: at(0))
        places.noteFailure(key, session: UUID(), now: at(1))
        places.noteFailure(key, session: UUID(), now: at(2))
        XCTAssertFalse(places.skipsDrafts(key, now: at(2.01)))

        places.noteFailure(key, session: UUID(), now: at(31))
        places.noteFailure(key, session: UUID(), now: at(32))
        XCTAssertTrue(places.skipsDrafts(key, now: at(32.01)), "the clean swap is over 30 days old")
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
}
