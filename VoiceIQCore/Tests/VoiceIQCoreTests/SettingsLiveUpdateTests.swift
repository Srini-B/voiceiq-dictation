import XCTest
@testable import VoiceIQCore

/// The settings live-audit contract: every write announces itself, so runtime
/// surfaces can re-render the moment a toggle flips (dogfood: "I turned the
/// resting indicator on and off and it didn't work").
final class SettingsLiveUpdateTests: XCTestCase {
    private let settings = SettingsStore()

    override func tearDown() {
        for key in ["showIdleIndicator", "soundsEnabled", "dictationTrigger", "audioRetentionDays"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func expectChange(forKey key: String, during action: () -> Void) {
        let posted = expectation(description: "gtSettingDidChange(\(key))")
        let observer = NotificationCenter.default.addObserver(
            forName: .gtSettingDidChange, object: nil, queue: nil
        ) { note in
            if note.object as? String == key {
                posted.fulfill()
            }
        }
        action()
        wait(for: [posted], timeout: 1)
        NotificationCenter.default.removeObserver(observer)
    }

    func testEverySetterPostsItsKey() {
        expectChange(forKey: "showIdleIndicator") { settings.setShowIdleIndicator(false) }
        expectChange(forKey: "soundsEnabled") { settings.setSoundsEnabled(false) }
        expectChange(forKey: "dictationTrigger") { settings.setDictationTrigger(.modifier(.fn)) }
        expectChange(forKey: "audioRetentionDays") { settings.setAudioRetentionDays(7) }
    }
}

final class DictionaryImportTests: XCTestCase {
    private let store = DictionaryStore()

    private func clear() {
        for key in ["dictionaryEntries", "dictionaryTombstones", DictionaryStore.backupKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func setUp() { clear() }

    override func tearDown() { clear() }

    func testHeaderRowIsDropped() {
        XCTAssertEqual(store.importCSV("term,misspelling\nKubernetes,cooper netties"), 1)
        XCTAssertEqual(store.entries().map(\.term), ["Kubernetes"])
    }

    func testHeaderlessFirstRowStartingWithTermIsKept() {
        // "terminal" hasPrefix("term") — the old sniff ate this real entry.
        XCTAssertEqual(store.importCSV("terminal,termie\nKubernetes,"), 2)
        XCTAssertEqual(store.entries().map(\.term), ["terminal", "Kubernetes"])
    }

    func testImportDedupesAgainstExistingAndItself() {
        _ = store.add(term: "Gemini")
        let count = store.importCSV("gemini,\nGemini,\nVeo,\nveo,")
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.entries().map(\.term), ["Gemini", "Veo"])
    }

    /// One entry a build can't read (a newer build's source, a malformed
    /// object) must not empty the list, or the next save wipes it.
    func testUnreadableEntryDoesNotWipeTheList() {
        let json = """
        [
          {"id":"11111111-1111-1111-1111-111111111111","term":"Kubernetes","starred":false,"createdAt":0,"source":"manual"},
          {"id":"22222222-2222-2222-2222-222222222222","term":"Supabase","starred":false,"createdAt":0,"source":"future"},
          {"id":"not a uuid","starred":"yes"}
        ]
        """
        UserDefaults.standard.set(Data(json.utf8), forKey: "dictionaryEntries")

        XCTAssertEqual(store.entries().map(\.term), ["Kubernetes", "Supabase"])
        XCTAssertEqual(store.entries().last?.source, .manual)

        XCTAssertTrue(store.add(term: "Gemini"))
        XCTAssertEqual(store.entries().map(\.term), ["Kubernetes", "Supabase", "Gemini"])
    }

    func testSkippedEntriesAreBackedUp() {
        let data = Data("""
        [null, 7, {"id":"33333333-3333-3333-3333-333333333333","starred":false,"createdAt":0},
         {"id":"11111111-1111-1111-1111-111111111111","term":"Kubernetes","starred":false,"createdAt":0}]
        """.utf8)
        UserDefaults.standard.set(data, forKey: "dictionaryEntries")

        XCTAssertEqual(store.entries().map(\.term), ["Kubernetes"])
        XCTAssertTrue(store.add(term: "Gemini"))
        XCTAssertEqual(UserDefaults.standard.data(forKey: DictionaryStore.backupKey), data)
    }

    func testExistingBackupIsNeverOverwritten() {
        let first = Data(#"[{"term":"no id"}, {"id":"11111111-1111-1111-1111-111111111111","term":"Kubernetes","starred":false,"createdAt":0}]"#.utf8)
        UserDefaults.standard.set(first, forKey: "dictionaryEntries")
        _ = store.entries()
        UserDefaults.standard.set(Data(#"{"not":"a list"}"#.utf8), forKey: "dictionaryEntries")
        XCTAssertEqual(store.entries(), [])
        XCTAssertEqual(UserDefaults.standard.data(forKey: DictionaryStore.backupKey), first)
    }

    func testUnknownSourceIsWrittenBackAsRead() throws {
        UserDefaults.standard.set(Data("""
        [{"id":"22222222-2222-2222-2222-222222222222","term":"Supabase","starred":false,"createdAt":0,"source":"future"}]
        """.utf8), forKey: "dictionaryEntries")
        XCTAssertEqual(store.entries().first?.source, .manual)

        XCTAssertTrue(store.add(term: "Gemini"))
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: "dictionaryEntries"))
        let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [[String: Any]])
        XCTAssertEqual(objects.map { $0["source"] as? String }, ["future", "manual"])

        var entry = try XCTUnwrap(store.entries().first)
        entry.source = .auto
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        XCTAssertEqual(encoded["source"] as? String, "auto")
    }

    func testSnapshotKeepsGoodEntriesWithoutTombstones() throws {
        let data = Data("""
        {"entries":[{"id":"bad"},
          {"id":"11111111-1111-1111-1111-111111111111","term":"Kubernetes","starred":false,"createdAt":0,"source":7}]}
        """.utf8)
        let snapshot = try JSONDecoder().decode(DictionarySnapshot.self, from: data)
        XCTAssertEqual(snapshot.entries.map(\.term), ["Kubernetes"])
        XCTAssertEqual(snapshot.entries.first?.source, .manual)
        XCTAssertEqual(snapshot.tombstones, [:])
    }

    func testSpellingsPrioritizeStarred() {
        for i in 0..<12 {
            _ = store.add(term: "term\(i)", misspelling: "wrong\(i)")
        }
        // Star the OLDEST entry — insertion order would leave it last.
        let oldest = store.entries().first!
        store.toggleStar(id: oldest.id)
        let spellings = store.spellings()
        XCTAssertEqual(spellings.count, 10)
        XCTAssertEqual(spellings.first?.right, oldest.term,
                       "starred entries must lead the prompt's spelling hints")
    }
}
