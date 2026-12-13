import XCTest
import os
@testable import VoiceIQCore
import VoiceIQSpeech

/// Names from voices heard in earlier meetings, whatever app the call was in.
final class SpeakerVoicesTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SpeakerVoicesTests-\(UUID().uuidString)")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func voice(_ values: [Float], seconds: Double = 60) -> SpeakerVoice {
        SpeakerVoice(embedding: SpeakerVoices.unit(values)!, seconds: seconds)
    }

    /// A meeting on this Mac with saved voices and the names the user typed.
    @discardableResult
    private func meeting(_ voices: [String: SpeakerVoice], names: [String: String], daysAgo: Double = 1,
                         screen: ScreenNames? = nil) throws -> MeetingID {
        var meta = MeetingMeta(id: MeetingID(), startedAt: Date(timeIntervalSinceNow: -daysAgo * 86_400), status: .done)
        meta.speakerNames = names
        meta.screenNames = screen
        let folder = try store.create(meta: meta)
        SpeakerVoices.save(voices, folder: folder)
        return meta.id
    }

    func testWeSpeakerPairsOnBothSidesOfNamingAndLearningCutoffs() {
        let query = [Float](repeating: 1 / 16, count: 256)
        func at(_ distance: Float) -> [Float] {
            let dot = 1 - distance, side = (1 - dot * dot).squareRoot()
            return query.indices.map { (dot + ($0 < 128 ? side : -side)) / 16 }
        }
        func check(_ first: Float, _ second: Float, named: Bool, weight: Float?) {
            let a = at(first), b = at(second)
            let voices = ["a": SpeakerVoice(embedding: a, seconds: 10), "b": SpeakerVoice(embedding: b, seconds: 10)]
            XCTAssertEqual(SpeakerVoices.owner(voices, known: query), named ? "a" : nil)
            let people = [KnownVoices.Person(name: "Ann", average: at(1), prints: [a]),
                          KnownVoices.Person(name: "Bo", average: b, prints: [])]
            let result = SpeakerVoices.named(nil, voices: ["s": SpeakerVoice(embedding: query, seconds: 10)], known: people, typed: [:])
            XCTAssertEqual(result?.speakers["s"]?.name, named ? "Ann" : nil)
            let best = people[0].distance(to: query), next = people[1].distance(to: query)
            XCTAssertEqual(best, 1 - zip(query, a).reduce(Float.zero) { $0 + $1.0 * $1.1 })
            XCTAssertEqual(KnownVoices.weight(best: best, runnerUp: next), weight)
        }
        for delta: Float in [-0.00001, 0.00001] {
            check(0.3 + delta, 0.8, named: delta < 0, weight: delta < 0 ? 0.05 : nil)
            check(0.2 + delta, 0.8, named: true, weight: delta < 0 ? 0.15 : 0.05)
            check(0.15, 0.25 + delta, named: delta > 0, weight: nil)
            check(0.25, 0.45 + delta, named: true, weight: delta > 0 ? 0.05 : nil)
            check(0.15, 0.45 + delta, named: true, weight: delta > 0 ? 0.15 : 0.05)
        }
    }

    func testVoiceLibraryScan() {
        guard ProcessInfo.processInfo.environment["VOICE_BENCH"] == "1" else { return }
        var seed: UInt64 = 42
        func vector() -> [Float] {
            voice((0..<256).map { _ in
                seed = seed &* 6364136223846793005 &+ 1
                return Float(Int32(truncatingIfNeeded: seed >> 32))
            }).embedding
        }
        let library = (0..<100).map { i in
            let mean = vector()
            let prints = (0..<8).map { _ in voice(zip(mean, vector()).map { $0 + 0.5 * $1 }).embedding }
            return KnownVoices.Person(name: "Person \(i)", average: mean, prints: prints)
        }
        let queries = [3, 25, 51, 99].map { SpeakerVoice(embedding: library[$0].prints[7], seconds: 10) }
        let voices = Dictionary(uniqueKeysWithValues: queries.enumerated().map { (String($0.offset), $0.element) })
        let start = ContinuousClock.now
        var correct = 0
        for _ in 0..<500 {
            let names = SpeakerVoices.named(nil, voices: voices, known: library, typed: [:])?.speakers
            if names?["0"]?.name == "Person 3", names?["1"]?.name == "Person 25",
               names?["2"]?.name == "Person 51", names?["3"]?.name == "Person 99" { correct += 1 }
        }
        print("Voice library: \(correct) correct scans in \(ContinuousClock.now - start)")
        XCTAssertEqual(correct, 500)
    }

    func testBlankVoiceNamesKeepSuggestionsAndOfferNoReset() throws {
        let screen = ScreenNames(seen: ["Alex"], speakers: ["s1": .init(name: "Alex", seen: 4, of: 5)])
        try meeting(["s1": voice([1, 0]), "s2": voice([0, 1])],
                    names: ["s1": " \t\n", "s2": "  "], screen: screen)
        let review = try VoiceReview(store: store)
        XCTAssertEqual(review.known.map(\.name), ["Alex"])
        XCTAssertEqual(review.unnamed.map(\.speaker), ["s2"])
        XCTAssertFalse((review.known + review.unnamed).contains(where: \.typed))
    }

    func testReviewCorrectsOnlyTheSourceAndChangesLaterMatches() throws {
        let alex = voice([1, 0]), bo = voice([0, 1])
        let first = try meeting(["s1": alex], names: ["s1": "Alex"], daysAgo: 2)
        let guess = ScreenNames(seen: [], speakers: ["s1": .init(name: "Alex", seen: 0, of: 0, byVoice: true)])
        let second = try meeting(["s1": alex, "s2": bo], names: [:], screen: guess)
        let review = try VoiceReview(store: store)
        XCTAssertEqual(review.known.map(\.meeting.id), [second, first])
        XCTAssertEqual(review.known.map(\.typed), [false, true])
        XCTAssertEqual(review.unnamed.map(\.speaker), ["s2"])
        let wrong = try XCTUnwrap(review.known.first)
        try store.renameVoice(wrong, to: "Chris")
        XCTAssertThrowsError(try store.renameVoice(wrong, to: "Stale"))
        XCTAssertEqual(store.list().last?.speakerNames["s1"], "Alex")
        let corrected = try VoiceReview(store: store)
        XCTAssertEqual(corrected.names, ["Chris"])
        XCTAssertEqual(corrected.other.map(\.meeting.id), [first])
        try store.renameVoice(XCTUnwrap(corrected.unnamed.first), to: "Bo")
        let later = SpeakerVoices.named(nil, voices: ["x": alex, "y": bo], known: KnownVoices(store: store).people, typed: [:])
        XCTAssertEqual(later?.speakers.mapValues(\.name), ["x": "Chris", "y": "Bo"])
        let updated = try VoiceReview(store: store)
        try store.renameVoice(XCTUnwrap(updated.known.first { $0.name == "Chris" }), to: "")
        XCTAssertEqual(try VoiceReview(store: store).names, ["Alex", "Bo"])
    }

    func testReviewUsesOnlyCurrentGuestPrintsAndSamplesTheRightTurn() throws {
        XCTAssertTrue(try VoiceReview(store: store).names.isEmpty)
        let foreign = try JSONDecoder().decode(SpeakerVoice.self, from: Data(#"{"embedding":[1,0],"seconds":10,"modelVersion":"other"}"#.utf8))
        let legacy = try JSONDecoder().decode(SpeakerVoice.self, from: Data(#"{"embedding":[1,0],"seconds":10}"#.utf8))
        let id = try meeting(["you": voice([0, 1]), "s1": legacy, "s2": foreign, "s3": voice([1, 0], seconds: 4)], names: ["s1": "Kim"])
        let review = try VoiceReview(store: store)
        XCTAssertEqual(review.known.map(\.speaker), ["s1"])
        XCTAssertEqual(review.unnamed.map(\.speaker), ["s3"])
        XCTAssertTrue(try XCTUnwrap(review.unnamed.first).short)
        let source = try XCTUnwrap(review.known.first)
        try store.save(transcript: [
            .init(speaker: "s2", text: "Other", chunkIndex: 0, start: 0, end: 20),
            .init(speaker: "s1", text: "Short", chunkIndex: 0, start: 21, end: 22),
            .init(speaker: "s1", text: "Long", chunkIndex: 0, start: 25, end: 40)
        ], id: id)
        XCTAssertNil(store.voiceSample(source))
        let folder = try store.requiredFolder(id)
        try Data().write(to: folder.appendingPathComponent("mic.caf"))
        let sample = try XCTUnwrap(store.voiceSample(source))
        XCTAssertEqual(sample.start, 25)
        XCTAssertEqual(sample.end, 33)
        SpeakerVoices.save(["s1": voice([0, 1])], folder: folder)
        XCTAssertThrowsError(try store.renameVoice(source, to: "Wrong speaker"))
        XCTAssertNil(store.voiceSample(source))
    }

    func testKnownVoicesListsTheMeetingsDirectoryOnce() throws {
        try meeting(["s1": voice([1, 0, 0])], names: ["s1": "Ann"], daysAgo: 2)
        try meeting(["s1": voice([0, 1, 0])], names: ["s1": "Bo"])
        let current = try meeting(["s1": voice([0, 0, 1])], names: ["s1": "Cam"], daysAgo: 0)
        let scans = OSAllocatedUnfairLock(initialState: 0)
        let counted = MeetingStore(root: root) { url in
            scans.withLock { $0 += 1 }
            return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
        let known = KnownVoices(store: counted, excluding: current)
        XCTAssertEqual(Set(known.people.map(\.name)), ["Ann", "Bo"])
        XCTAssertEqual(scans.withLock { $0 }, 1)
    }

    func testANamedVoiceNamesTheClosestUnnamedSpeakerOnce() throws {
        try meeting(["s1": voice([1, 0, 0, 0]), "s2": voice([0, 1, 0, 0]), "s3": voice([0, 0, 1, 0])],
                    names: ["s1": "Priya Raman", "s2": "Arun", "s3": ""])
        let known = KnownVoices(store: store)
        XCTAssertEqual(Set(known.people.map(\.name)), ["Priya Raman", "Arun"], "a cleared name is no one's voice")

        let heard = [
            "s1": voice([0.95, 0.3, 0, 0]),  // Priya
            "s2": voice([0.7, 0.7, 0, 0]),   // as close to Priya as to Arun: nobody
            "s3": voice([0.1, 1, 0, 0]),     // Arun, but the screen gave Arun to s4
            "s4": voice([0, 0, 0, 1]),
            "s5": voice([1, 0.05, 0, 0], seconds: 2),  // too little voice to tell
        ]
        let screen = ScreenNames(seen: ["Arun"], speakers: ["s4": .init(name: "Arun", seen: 5, of: 6)])
        let named = try XCTUnwrap(SpeakerVoices.named(screen, voices: heard, known: known.people, typed: [:]))
        XCTAssertEqual(named.speakers.mapValues(\.name), ["s1": "Priya Raman", "s4": "Arun"])
        XCTAssertEqual(named.speakers["s1"]?.reason, "Sounds like Priya Raman from an earlier meeting")

        // A name typed in this meeting is not given again, and the voice
        // closest to it does not fall back to its second-closest name.
        XCTAssertNil(SpeakerVoices.named(nil, voices: heard, known: known.people, typed: ["s3": "Priya Raman"]))
    }

    /// A voice name the user typed over is not given again until the user
    /// names that person in a later meeting; a confirmed one counts as named.
    func testACorrectedVoiceNameWaitsUntilThePersonIsNamedAgain() throws {
        try meeting(["s1": voice([1, 0, 0, 0])], names: ["s1": "Priya Raman"], daysAgo: 4)
        let guess = { (name: String) in
            ScreenNames(seen: [], speakers: ["s1": .init(name: name, seen: 0, of: 0, reason: "Sounds like \(name)", byVoice: true)])
        }
        try meeting(["s1": voice([0.9, 0.4, 0, 0])], names: ["s1": "Arun"], daysAgo: 3, screen: guess("Priya Raman"))
        XCTAssertEqual(KnownVoices(store: store).people.map(\.name), ["Arun"])

        // A redo writes the names again; the correction survives it, and a
        // voice name the user agreed with is not kept as one.
        let redone = SpeakerVoices.keepingCorrections(nil, earlier: guess("Priya Raman"), typed: ["s1": "Arun"])
        XCTAssertEqual(redone?.speakers["s1"]?.name, "Priya Raman")
        XCTAssertNil(SpeakerVoices.keepingCorrections(nil, earlier: guess("Priya Raman"), typed: ["s1": "priya raman"]))

        // Confirmed, by voice, in the same week: still waiting, since it is older.
        try meeting(["s1": voice([1, 0.05, 0, 0])], names: ["s1": "Priya Raman"], daysAgo: 5, screen: guess("Priya Raman"))
        XCTAssertEqual(KnownVoices(store: store).people.map(\.name), ["Arun"])

        try meeting(["s2": voice([1, 0, 0.05, 0])], names: ["s2": "priya raman"], daysAgo: 2)
        // The newest typed spelling wins.
        XCTAssertEqual(Set(KnownVoices(store: store).people.map(\.name)), ["Arun", "priya raman"])
    }

    /// The call window names someone once; after that their voice learns
    /// from rock-solid matches alone, and nothing unsure moves it.
    func testAVoiceLearnsFromStrongMatchesAndFreezesWhenUnsure() throws {
        typealias Heard = KnownVoices.Meeting
        let dana = voice([1, 0, 0, 0]), drifted = voice([0.97, 0.24, 0, 0])
        let first = Heard(voices: ["s1": dana], typed: [:], clues: ["s1": "Dana"], byVoice: [:])
        let strong = Heard(voices: ["s1": drifted], typed: [:], clues: [:], byVoice: ["s1": "Dana"])
        let learned = KnownVoices(newestFirst: [strong, first])
        let average = try XCTUnwrap(learned.people.first { $0.name == "Dana" }?.average)
        // 15 % of the way from Dana's first voice toward the new one.
        let expected = SpeakerVoices.unit(zip(dana.embedding, drifted.embedding).map { $0 * 0.85 + $1 * 0.15 })!
        zip(average, expected).forEach { XCTAssertEqual($0, $1, accuracy: 1e-5) }

        // Unsure: as close to Dana as to Omar, or a clue for someone else.
        // Neither moves Dana.
        let omar = Heard(voices: ["s1": voice([0, 1, 0, 0])], typed: ["s1": "Omar"], clues: [:], byVoice: [:])
        let between = Heard(voices: ["s2": voice([0.75, 0.66, 0, 0])], typed: [:], clues: [:], byVoice: [:])
        let otherClue = Heard(voices: ["s1": voice([0.99, 0.1, 0, 0])], typed: [:], clues: ["s1": "Lena"], byVoice: [:])
        let unsure = KnownVoices(newestFirst: [otherClue, between, omar, strong, first])
        XCTAssertEqual(unsure.people.first { $0.name == "Dana" }?.average, average)
        // A clue for a voice that is already someone else's makes no one new.
        XCTAssertEqual(Set(unsure.people.map(\.name)), ["Dana", "Omar"])
    }

    /// A clue that named the wrong voice is undone by the first typed name,
    /// and a second voice in that meeting can't pull the person toward itself.
    func testATypedNameReplacesAWrongClueAndClaimsThePersonForItsMeeting() throws {
        typealias Heard = KnownVoices.Meeting
        // nearArun sounds like the clue's voice for Priya: without one person per
        // meeting it would pull her restarted voice back toward Arun.
        let arun = voice([0, 1, 0, 0]), priya = voice([1, 0, 0, 0]), nearArun = voice([0.2, 0.98, 0, 0])
        let wrongClue = Heard(voices: ["s1": arun], typed: [:], clues: ["s1": "PRIYA "], byVoice: [:])
        let typed = Heard(voices: ["s1": priya, "s2": nearArun], typed: ["s1": "Priya"], clues: [:], byVoice: [:])
        let known = KnownVoices(newestFirst: [typed, wrongClue])
        let person = try XCTUnwrap(known.people.first)
        XCTAssertEqual(known.people.map(\.name), ["Priya"])
        XCTAssertEqual(person.average, priya.embedding)
        XCTAssertGreaterThan(person.distance(to: arun.embedding), SpeakerVoices.sameVoice, "Arun's voice no longer sounds like Priya")

        // Typed as Priya by mistake, corrected, then Priya typed on her own
        // voice: none of Arun's voice is left in hers.
        let mistyped = Heard(voices: ["s1": arun], typed: ["s1": "Priya"], clues: [:], byVoice: [:])
        let corrected = Heard(voices: ["s1": arun, "s2": priya], typed: ["s1": "Arun", "s2": "Priya"], clues: [:], byVoice: ["s1": "Priya"])
        let again = Heard(voices: ["s1": priya], typed: ["s1": "Priya"], clues: [:], byVoice: [:])
        let restarted = KnownVoices(newestFirst: [again, corrected, mistyped])
        let back = try XCTUnwrap(restarted.people.first { $0.name == "Priya" })
        XCTAssertEqual(back.prints, [priya.embedding])
        XCTAssertGreaterThan(back.distance(to: arun.embedding), SpeakerVoices.sameVoice)
        // With the meeting that first taught Priya deleted, typing her again
        // still brings her back.
        XCTAssertEqual(KnownVoices(newestFirst: [again, corrected]).people.first { $0.name == "Priya" }?.prints, [priya.embedding])
    }

    func testLegacyVoicesStillMatchButAnotherModelCannotTeachOrName() throws {
        let legacy = try JSONDecoder().decode(SpeakerVoice.self, from: Data(#"{"embedding":[1,0],"seconds":10}"#.utf8))
        let foreign = try JSONDecoder().decode(SpeakerVoice.self, from: Data(#"{"embedding":[1,0],"seconds":10,"modelVersion":"other"}"#.utf8))
        let id = try meeting(["s1": legacy, "s2": foreign, "you": foreign], names: ["s1": "Alex", "s2": "Lee"])
        let saved = try XCTUnwrap(store.synced(id: id)?.voices)
        XCTAssertEqual(saved["s2"]?.modelVersion, "other")
        let encoded = try JSONEncoder().encode(saved["s1"])
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("modelVersion"))
        let known = KnownVoices(store: store)
        XCTAssertNil(known.owner)
        XCTAssertEqual(known.people.map(\.name), ["Alex"])
        XCTAssertNil(SpeakerVoices.named(nil, voices: ["s3": foreign], known: known.people, typed: [:]))
        let names = SpeakerVoices.named(nil, voices: ["s3": voice([1, 0])], known: known.people, typed: [:])
        XCTAssertEqual(names?.speakers["s3"]?.name, "Alex")
    }

    /// A speaker named on one device is known by voice on the other.
    func testVoicesTravelWithTheMeeting() throws {
        let id = try meeting(["s1": voice([1, 0, 0, 0])], names: ["s1": "Priya Raman"])
        let sent = try XCTUnwrap(store.synced(id: id))
        XCTAssertEqual(sent.voices?["s1"]?.modelVersion, "wespeaker@df2625ac79a7ac6b65ad868fee6d80f320da4232")
        let other = MeetingStore(root: root.appendingPathComponent("other-device", isDirectory: true))
        other.applyFromCloud(sent, systemFields: Data())
        XCTAssertEqual(KnownVoices(store: other).people.map(\.name), ["Priya Raman"])

        // Two edits in a row from a build without voices both land here, and
        // the voices kept here are not sent over them.
        store.markSent(sent, systemFields: Data())
        var edit = sent
        edit.voices = nil
        for title in ["Budget review", "Budget review, final"] {
            edit.meta.title = title
            XCTAssertFalse(store.applyFromCloud(edit, systemFields: Data()), title)
            XCTAssertEqual(store.list().first { $0.id == id }?.title, title)
            XCTAssertFalse(store.needsUpload(id: id), title)
        }
        XCTAssertEqual(SpeakerVoices.load(folder: try XCTUnwrap(store.folder(for: id))).keys.sorted(), ["s1"])

        // Cleared here (redone without the speaker model): the other device
        // drops them too instead of keeping its old copy.
        SpeakerVoices.save([:], folder: try XCTUnwrap(store.folder(for: id)))
        let cleared = try XCTUnwrap(store.synced(id: id))
        XCTAssertEqual(cleared.voices, [:])
        other.applyFromCloud(cleared, systemFields: Data())
        XCTAssertTrue(KnownVoices(store: other).people.isEmpty)
    }

    /// With no call to say whose the mic is, the owner's voice from earlier
    /// calls finds them, and the others keep their IDs, so a name typed for
    /// Speaker 2 before a retry still labels the same person.
    func testTheOwnersVoiceFromCallsFindsThemInARoom() throws {
        try meeting([MeetingSpeaker.you: voice([0, 0, 1, 0.1]), "s1": voice([1, 0, 0, 0])], names: [:])
        try meeting([MeetingSpeaker.you: voice([0, 0, 1, -0.1])], names: [:], daysAgo: 2)
        let known = KnownVoices(store: store)

        let folder = root.appendingPathComponent("room", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SpeakerVoices.save(["s1": voice([0, 0.1, 1, 0]), "s2": voice([1, 0, 0, 0])], folder: folder)
        let room = [
            TranscriptSegment(speaker: "s1", text: "Shall we start?", chunkIndex: 0, start: 0),
            TranscriptSegment(speaker: "s2", text: "Yes, I have the numbers.", chunkIndex: 0, start: 3),
        ]
        let found = SpeakerVoices.findingOwner(room, folder: folder, known: known)
        XCTAssertEqual(found.map(\.speaker), [MeetingSpeaker.you, "s2"])
        XCTAssertEqual(SpeakerVoices.load(folder: folder)["s2"]?.embedding, voice([1, 0, 0, 0]).embedding)
        // A voice matched in a room never becomes the owner's known voice.
        XCTAssertEqual(Set(SpeakerVoices.load(folder: folder).keys), ["s2"])

        // A call already says who the owner is.
        let call = [TranscriptSegment(speaker: MeetingSpeaker.you, text: "Hi", chunkIndex: 0), room[1]]
        XCTAssertEqual(SpeakerVoices.findingOwner(call, folder: folder, known: known).map(\.speaker), [MeetingSpeaker.you, "s2"])
    }

    /// A fresh redo whose speaker model fails keeps none of the voices saved
    /// for the earlier transcript: its speaker IDs may name other people now.
    func testAFailedSpeakerModelLeavesNoVoicesFromAnEarlierTranscript() async throws {
        let folder = root.appendingPathComponent("room", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, talks) in [("mic.caf", true), ("system.caf", false)] {
            try FarSideSpeakers.writeMix(duration: 20, samples: { range in
                (Int(range.lowerBound * TrackAudio.sampleRate)..<Int(range.upperBound * TrackAudio.sampleRate)).map { index in
                    talks ? Int16(9_000 * sin(2 * .pi * 300 * Double(index) / TrackAudio.sampleRate)) : Int16(index % 7 - 3)
                }
            }, to: folder.appendingPathComponent(name))
        }
        SpeakerVoices.save(["s1": voice([1, 0, 0, 0]), "s2": voice([0, 1, 0, 0])], folder: folder)
        struct ModelFailed: Error {}
        let redo = [TranscriptSegment(speaker: "s1", text: "Shall we start?", chunkIndex: 0, start: 0, end: 3)]

        let room = try await SpeakerVoices.keep(redo, folder: folder, model: { _ in throw ModelFailed() })

        XCTAssertFalse(room)
        XCTAssertEqual(SpeakerVoices.load(folder: folder), [:])
    }

    /// On a call where only the owner has turns (the far side only played
    /// sound, or every far-side line was deleted), the speaker model doesn't
    /// run over the system track: there is no far-side voice to keep.
    func testACallWithNoFarSideTurnsRunsNoSpeakerModelOnTheSystemTrack() async throws {
        let folder = root.appendingPathComponent("call", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The far side talks 3–28 s over the system track's hiss; the mic only hisses.
        for (name, talks) in [("mic.caf", false), ("system.caf", true)] {
            try FarSideSpeakers.writeMix(duration: 30, samples: { range in
                (Int(range.lowerBound * TrackAudio.sampleRate)..<Int(range.upperBound * TrackAudio.sampleRate)).map { index in
                    let time = Double(index) / TrackAudio.sampleRate
                    return talks && (3.0..<28.0).contains(time) ? Int16(9_000 * sin(2 * .pi * 300 * time)) : Int16(index % 7 - 3)
                }
            }, to: folder.appendingPathComponent(name))
        }
        final class Runs: @unchecked Sendable { var count = 0 }
        let runs = Runs()
        let model: MeetingTranscriber.FarSideDiarizer = { _ in
            runs.count += 1
            return LocalMeetingResult(words: [], segments: [LocalMeetingResult.Segment(speaker: 0, start: 0, end: 30)])
        }
        let ownerOnly = [TranscriptSegment(speaker: MeetingSpeaker.you, text: "Okay.", chunkIndex: 0, start: 1, end: 2)]

        let room = try await SpeakerVoices.keep(ownerOnly, folder: folder, model: model)

        XCTAssertFalse(room, "a call")
        XCTAssertEqual(runs.count, 0)
        XCTAssertEqual(SpeakerVoices.load(folder: folder), [:])

        // A far-side turn: the model runs once over the system track.
        let withFarSide = ownerOnly + [TranscriptSegment(speaker: "s1", text: "Welcome, everyone.", chunkIndex: 0, start: 3, end: 25)]
        _ = try await SpeakerVoices.keep(withFarSide, folder: folder, model: model)
        XCTAssertEqual(runs.count, 1)
    }
}
