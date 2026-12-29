import Combine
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

    func testFirstShortcutRemainsTheHintAfterRelaunch() throws {
        let list: [DictationTrigger] = [.combo(HotkeyKey.microphone), .modifier(.rightOption)]
        UserDefaults.standard.set(try JSONEncoder().encode(list), forKey: "dictationTrigger")
        XCTAssertEqual(SettingsStore().dictationTrigger, .combo(HotkeyKey.microphone))
    }

    func testAddingToASingleShortcutPreservesOrderAndPromotesNextOnRemoval() throws {
        let mic = DictationTrigger.combo(HotkeyKey.microphone)
        UserDefaults.standard.set(try JSONEncoder().encode(mic), forKey: "dictationTrigger")
        XCTAssertEqual(settings.dictationTriggers, [mic])
        settings.setDictationTriggers(settings.dictationTriggers + [.modifier(.rightOption), .middleMouse])
        XCTAssertEqual(SettingsStore().dictationTriggers, [mic, .modifier(.rightOption), .middleMouse])
        settings.setDictationTriggers(Array(settings.dictationTriggers.dropFirst()))
        XCTAssertEqual(settings.dictationTrigger, .modifier(.rightOption))
    }

    @MainActor func testDictationRechecksBothKeysAndProviderChanges() {
        for key in ["apiKey", "geminiApiKey", "cloudProvider"] {
            XCTAssertTrue(KeychainStore.affectsModelKey(key), key)
        }
        XCTAssertFalse(KeychainStore.affectsModelKey("soundsEnabled"))
    }

    @MainActor func testSwitchingProviderWakesWaitingMeetingsWithoutSavingAnotherKey() async throws {
        defer { UserDefaults.standard.removeObject(forKey: "cloudProvider") }
        settings.setCloudProvider(.assemblyAI)
        var retries = 0
        let observer = KeychainStore.serviceChanges.sink { _ in retries += 1 }
        defer { observer.cancel() }
        settings.setSoundsEnabled(false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(retries, 0)
        settings.setCloudProvider(.gemini)
        for _ in 0..<100 where retries == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(retries, 1)
        // A single approval saves a key, records consent and sets the provider.
        NotificationCenter.default.post(name: .apiKeySaved, object: nil)
        NotificationCenter.default.post(name: .apiKeySaved, object: nil)
        settings.setCloudProvider(.assemblyAI)
        for _ in 0..<100 where retries == 1 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(retries, 2)
        NotificationCenter.default.post(name: .apiKeySaved, object: nil)
        for _ in 0..<100 where retries == 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(retries, 3)
    }

    @MainActor func testUsableServiceCancelsOldMeetingRetryAndRestartsAtFiveMinutes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for usable in [false, true] {
            let engine = MeetingEngine(clients: .keyless, store: MeetingStore(root: root), hasKey: { usable })
            engine.scheduleWaitingRetry(online: true)
            let pending = try XCTUnwrap(engine.waitingRetry)
            defer { pending.cancel() }
            XCTAssertEqual(engine.waitingDelay, .seconds(600))
            engine.transcribeWaiting()
            XCTAssertEqual(pending.isCancelled, usable)
            XCTAssertEqual(engine.waitingRetry == nil, usable)
            XCTAssertEqual(engine.waitingDelay, .seconds(usable ? 300 : 600))
        }
    }

    func testMeetingSummaryTracksOtherWindowsAndMacs() throws {
        let key = "meetingSummaryLength"
        let original = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(original, forKey: key) }
        let shared = try XCTUnwrap(SharedSetting.mac.first { $0.key == key })
        expectChange(forKey: key) { SettingsStore().setMeetingSummaryLength(.detailed) }
        XCTAssertEqual(shared.value, .string("detailed"))
        expectChange(forKey: key) { shared.apply(.string("short")) }
        XCTAssertEqual(settings.meetingSummaryLength, .short)
        expectChange(forKey: key) { shared.apply(nil) }
        XCTAssertEqual(settings.meetingSummaryLength, .detailed)
        XCTAssertNil(shared.value)
    }

    func testEverySetterPostsItsKey() {
        expectChange(forKey: "showIdleIndicator") { settings.setShowIdleIndicator(false) }
        expectChange(forKey: "soundsEnabled") { settings.setSoundsEnabled(false) }
        expectChange(forKey: "dictationTrigger") { settings.setDictationTriggers([.default, .modifier(.rightOption)]) }
        expectChange(forKey: "audioRetentionDays") { settings.setAudioRetentionDays(7) }
    }

    @MainActor func testOpenProviderLabelsFollowSwitchAndSyncedKey() async throws {
        defer { UserDefaults.standard.removeObject(forKey: "cloudProvider") }
        settings.setCloudProvider(.assemblyAI)
        let selection = CloudProviderSelection()
        XCTAssertEqual(selection.provider, .assemblyAI)
        settings.setCloudProvider(.gemini)
        for _ in 0..<50 where selection.provider != .gemini { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(selection.provider, .gemini)

        UserDefaults.standard.set("assemblyai", forKey: "cloudProvider")
        NotificationCenter.default.post(name: .gtSettingDidChange, object: "geminiApiKey")
        for _ in 0..<50 where selection.provider != .assemblyAI { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(selection.provider, .assemblyAI)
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

    func testAWordCanBeHeardSeveralWaysButNoPairTwice() {
        XCTAssertTrue(store.add(term: "Kubernetes", misspelling: "cooper netties"))
        XCTAssertTrue(store.add(term: "kubernetes", misspelling: "cube or net ease"))
        XCTAssertFalse(store.add(term: "KUBERNETES", misspelling: "Cooper Netties"))
        XCTAssertFalse(store.add(term: "Kubernetes"))
        XCTAssertEqual(store.entries().map(\.term), ["Kubernetes"])
        XCTAssertEqual(store.entries().first?.misspellings, ["cooper netties", "cube or net ease"])
        XCTAssertEqual(ReplacementEngine.apply(store.replacementRules(), to: "cooper netties and cube or net ease"),
                       "Kubernetes and Kubernetes")
        XCTAssertEqual(store.spellings().map(\.wrong), ["cooper netties", "cube or net ease"])
        // A CSV row per pair, read back as the same pairs.
        let csv = store.exportCSV()
        clear()
        XCTAssertEqual(store.importCSV(csv), 2)
        XCTAssertEqual(store.entries().map(\.misspellings), [["cooper netties", "cube or net ease"]])
    }

    /// Entries saved before heard-as lists, or since by a build without
    /// them, read as one heard form each; the first of each list is still
    /// written where such a build reads it.
    func testEntriesFromBeforeHeardAsListsReadAndStayReadable() throws {
        UserDefaults.standard.set(Data("""
        [{"id":"11111111-1111-1111-1111-111111111111","term":"Kubernetes","misspelling":"cooper netties","starred":false,"createdAt":0,"source":"manual"},
         {"id":"22222222-2222-2222-2222-222222222222","term":"Saran","misspelling":"Sharon","starred":false,"createdAt":0,"source":"auto"},
         {"id":"33333333-3333-3333-3333-333333333333","term":"Prayag","learnedFrom":"Pray Act","starred":false,"createdAt":0,"source":"auto"}]
        """.utf8), forKey: "dictionaryEntries")
        XCTAssertEqual(store.entries().map(\.misspellings), [["cooper netties"], [], []])
        XCTAssertEqual(store.entries().map(\.learnedFrom), [[], ["Sharon"], ["Pray Act"]])

        XCTAssertTrue(store.add(term: "Kubernetes", misspelling: "cube or net ease"))
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: "dictionaryEntries"))
        let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [[String: Any]])
        XCTAssertEqual(objects[0]["misspelling"] as? String, "cooper netties")
        XCTAssertEqual(objects[0]["misspellings"] as? [String], ["cooper netties", "cube or net ease"])
        XCTAssertEqual(objects[2]["learnedFrom"] as? String, "Pray Act")
        XCTAssertEqual(store.entries().first?.misspellings, ["cooper netties", "cube or net ease"])
    }

    func testAnEditKeepsTheEntryAndRefusesAPairAlreadyThere() throws {
        XCTAssertTrue(store.add(term: "Saran", learnedFrom: "Sharon", source: .auto))
        XCTAssertTrue(store.add(term: "Prayag", misspelling: "pray act"))
        let saran = try XCTUnwrap(store.entries().first { $0.term == "Saran" })

        XCTAssertTrue(store.edit(id: saran.id, term: " Saran ", heardAs: ["Sharon", "sarin", "Sarin", ""], starred: true))
        let edited = try XCTUnwrap(store.entries().first { $0.id == saran.id })
        XCTAssertEqual(edited.source, .auto)
        XCTAssertEqual(edited.learnedFrom, ["Sharon"])
        XCTAssertEqual(edited.misspellings, ["sarin"])
        XCTAssertTrue(edited.starred)

        XCTAssertFalse(store.edit(id: saran.id, term: "prayag", heardAs: ["Pray Act"], starred: false))
        XCTAssertFalse(store.edit(id: saran.id, term: "prayag", heardAs: [], starred: false))
        XCTAssertEqual(store.entries().count, 2)

        // Onto a word the dictionary has, with new pairs: those join it.
        XCTAssertTrue(store.edit(id: saran.id, term: "Prayag", heardAs: ["pray egg"], starred: false))
        XCTAssertEqual(store.entries().map(\.term), ["Prayag"])
        XCTAssertEqual(store.entries().first?.misspellings, ["pray act", "pray egg"])
        XCTAssertEqual(store.entries().first?.source, .manual)

        // A form the word had only learned is not a repeat when typed: it
        // becomes typed, as adding it would.
        XCTAssertTrue(store.add(term: "Ezhil", learnedFrom: "Ezel", source: .auto))
        XCTAssertTrue(store.add(term: "Ezil", misspelling: "ezel"))
        let ezil = try XCTUnwrap(store.entries().first { $0.term == "Ezil" })
        XCTAssertTrue(store.edit(id: ezil.id, term: "Ezhil", heardAs: ["ezel"], starred: false))
        let ezhil = try XCTUnwrap(store.entries().first { $0.term == "Ezhil" })
        XCTAssertEqual(ezhil.misspellings, ["ezel"])
        XCTAssertEqual(ezhil.learnedFrom, [])
    }

    /// A learned word renamed to the wording it was learned from is not
    /// left heard as itself, and onto a word already there it is refused.
    func testRenamingALearnedWordToItsHeardFormDropsThatForm() throws {
        XCTAssertTrue(store.add(term: "Qrinzox", learnedFrom: "qrinzo", source: .auto))
        let learned = try XCTUnwrap(store.entries().first)
        XCTAssertTrue(store.edit(id: learned.id, term: "Qrinzo", heardAs: ["qrinzo"], starred: false))
        XCTAssertEqual(store.entries().map(\.term), ["Qrinzo"])
        XCTAssertEqual(store.entries().first?.heardAs, [])
        XCTAssertEqual(store.entries().first?.source, .auto)

        clear()
        XCTAssertTrue(store.add(term: "Qrinzo"))
        XCTAssertTrue(store.add(term: "Qrinzox", learnedFrom: "qrinzo", source: .auto))
        let again = try XCTUnwrap(store.entries().first { $0.term == "Qrinzox" })
        XCTAssertFalse(store.edit(id: again.id, term: "Qrinzo", heardAs: ["qrinzo"], starred: false))
        XCTAssertEqual(store.entries().map(\.term), ["Qrinzo", "Qrinzox"])
    }

    func testDictionaryChangesSurviveClockRollback() throws {
        func roundTrip(_ snapshot: DictionarySnapshot) throws -> DictionarySnapshot {
            try JSONDecoder().decode(DictionarySnapshot.self, from: JSONEncoder().encode(snapshot))
        }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var word = DictionaryEntry(term: "Qrinzo", misspellings: ["krinzo"], starred: true)
        word.updatedAt = now.addingTimeInterval(100)
        let stale = DictionarySnapshot(entries: [word])
        word.starred = false
        word.misspellings = []
        let edited = try roundTrip(stale.saving([word], now: now))
        XCTAssertGreaterThan(try XCTUnwrap(edited.entries.first).updatedAt, word.updatedAt)
        let deleted = try roundTrip(edited.saving([], now: now))
        let restored = try roundTrip(deleted.saving([word], now: now))
        for (new, old) in [(edited, stale), (deleted, stale), (deleted, edited), (restored, deleted)] {
            XCTAssertEqual(DictionarySnapshot.merge(new, old, now: now), new)
            XCTAssertEqual(DictionarySnapshot.merge(old, new, now: now), new)
        }

        word.updatedAt = Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)
        let extreme = DictionarySnapshot(entries: [word])
        let removal = try roundTrip(extreme.saving([], now: now))
        XCTAssertTrue(DictionarySnapshot.merge(extreme, removal, now: now).entries.isEmpty)
    }

    func testDictionaryDevicesKeepIndependentEditsAndLaterRename() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var first = DictionaryEntry(term: "Qrinzo")
        var second = DictionaryEntry(term: "Vexlo")
        first.createdAt = now.addingTimeInterval(-2)
        second.createdAt = now.addingTimeInterval(-1)
        let base = DictionarySnapshot().saving([first, second], now: now)
        first.term = "Qrinza"
        second.starred = true
        let mac = base.saving([first, second], now: now.addingTimeInterval(1))
        first.term = "Qrinzi"
        let later = now.addingTimeInterval(2)
        let phone = base.saving([first, base.entries[1]], now: later)
        first.updatedAt = later
        second.updatedAt = now.addingTimeInterval(1)
        let expected = DictionarySnapshot(entries: [first, second])
        XCTAssertEqual(DictionarySnapshot.merge(mac, phone, now: later), expected)
        XCTAssertEqual(DictionarySnapshot.merge(phone, mac, now: later), expected)
    }

    /// The same word added on two devices, heard different ways, syncs to
    /// one entry heard both ways.
    func testSyncJoinsTheHeardFormsOfOneWordAddedOnTwoDevices() {
        var mac = DictionaryEntry(term: "Kubernetes", misspellings: ["cooper netties"])
        mac.createdAt = Date(timeIntervalSince1970: 100)
        let phone = DictionaryEntry(term: "kubernetes", misspellings: ["cube or net ease", "Cooper Netties"],
                                    learnedFrom: ["cuber nettis"])
        let merged = DictionarySnapshot.merge(DictionarySnapshot(entries: [mac]), DictionarySnapshot(entries: [phone]))
        XCTAssertEqual(merged.entries.map(\.id), [mac.id])
        XCTAssertEqual(merged.entries.first?.misspellings, ["cooper netties", "cube or net ease"])
        XCTAssertEqual(merged.entries.first?.learnedFrom, ["cuber nettis"])
        XCTAssertNotNil(merged.tombstones[phone.id.uuidString])
    }

    /// A build from before heard-as lists rewrites every entry it saves with
    /// only the first form of each kind, keeping the change time. Merged
    /// with that copy, nothing is lost, whichever side the copy is on.
    func testAnOlderBuildsRewriteLosesNoHeardForm() throws {
        var kubernetes = DictionaryEntry(term: "Kubernetes", misspellings: ["cooper netties", "cube or net ease"])
        kubernetes.updatedAt = Date(timeIntervalSince1970: 1_000)
        var saran = DictionaryEntry(term: "Saran", misspellings: ["sarun"], learnedFrom: ["Sharon"], source: .auto)
        saran.updatedAt = Date(timeIntervalSince1970: 1_000)
        let rewritten = try [kubernetes, saran].map { entry -> DictionaryEntry in
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
            object["misspellings"] = nil
            object["learnedFromList"] = nil
            return try JSONDecoder().decode(DictionaryEntry.self, from: JSONSerialization.data(withJSONObject: object))
        }
        XCTAssertEqual(rewritten.map(\.heardAs), [["cooper netties"], ["Sharon"]])
        let full = DictionarySnapshot(entries: [kubernetes, saran])
        let old = DictionarySnapshot(entries: rewritten)
        for merged in [DictionarySnapshot.merge(full, old), DictionarySnapshot.merge(old, full)] {
            XCTAssertEqual(merged.entries.first { $0.term == "Kubernetes" }?.misspellings, ["cooper netties", "cube or net ease"])
            XCTAssertEqual(merged.entries.first { $0.term == "Saran" }?.misspellings, ["sarun"])
            XCTAssertEqual(merged.entries.first { $0.term == "Saran" }?.learnedFrom, ["Sharon"])
        }
    }

    /// Device B folds its own copy of a word into the Mac's, which the Mac
    /// edited since; the Mac then gets B's result back at the same change
    /// time. Both end with every form.
    func testTwoDevicesAgreeAfterOneFoldsTheOthersWord() {
        var mac = DictionaryEntry(term: "Kubernetes", misspellings: ["k8s"])
        mac.createdAt = Date(timeIntervalSince1970: 100)
        mac.updatedAt = Date(timeIntervalSince1970: 300)
        var phone = DictionaryEntry(term: "kubernetes", misspellings: ["cube or net ease"], starred: true)
        phone.createdAt = Date(timeIntervalSince1970: 200)
        phone.updatedAt = Date(timeIntervalSince1970: 200)
        let onPhone = DictionarySnapshot.merge(DictionarySnapshot(entries: [phone]), DictionarySnapshot(entries: [mac]))
        XCTAssertEqual(onPhone.entries.first?.misspellings, ["k8s", "cube or net ease"])
        let onMac = DictionarySnapshot.merge(DictionarySnapshot(entries: [mac]), onPhone)
        XCTAssertEqual(onMac.entries.map(\.misspellings), [["k8s", "cube or net ease"]])
        XCTAssertEqual(onMac.entries.map(\.starred), [true])
        XCTAssertEqual(onMac, DictionarySnapshot.merge(onPhone, DictionarySnapshot(entries: [mac])))
    }

    /// A word learned on one device and typed with the same heard form on
    /// another keeps the typed rule.
    func testSyncKeepsATypedFormTheOtherCopyOnlyLearned() {
        var learned = DictionaryEntry(term: "Saran", learnedFrom: ["Sharon"], source: .auto)
        learned.createdAt = Date(timeIntervalSince1970: 100)
        let typed = DictionaryEntry(term: "Saran", misspellings: ["Sharon"])
        let merged = DictionarySnapshot.merge(DictionarySnapshot(entries: [learned]), DictionarySnapshot(entries: [typed]))
        XCTAssertEqual(merged.entries.map(\.misspellings), [["Sharon"]])
        XCTAssertEqual(merged.entries.map(\.learnedFrom), [[]])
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
