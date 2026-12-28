import XCTest
import VoiceIQBridge

final class DeliveryRouteTests: XCTestCase {
    private let messages = "com.apple.MobileSMS"
    private let safari = "com.apple.mobilesafari"
    private let made = Date(timeIntervalSince1970: 1_000_000)
    private let hello = Draft.fingerprint(before: "Hello ", after: nil)
    private let other = Draft.fingerprint(before: "Dear Sam", after: nil)

    private func field(_ host: String?, draft: String? = nil, session: UUID = UUID()) -> FieldIdentity {
        FieldIdentity(hostBundleID: host, documentID: session, draft: draft)
    }

    private func route(to destination: FieldIdentity?, in here: FieldIdentity, firstReturn: Bool = false,
                       takesProse: Bool = true, after seconds: TimeInterval = 1) -> Delivery.Route {
        Delivery(text: "On my way", createdAt: made, destination: destination)
            .route(in: here, handledID: nil, firstReturn: firstReturn, takesProse: takesProse,
                   now: made.addingTimeInterval(seconds))
    }

    // MARK: - The keyboard never left

    func testTheSameSessionTypesItWhateverElseDiffers() {
        let session = UUID()
        let stoppedIn = FieldIdentity(hostBundleID: messages, documentID: session, draft: nil)
        // The host failed to resolve this time, and the user typed meanwhile.
        let now = FieldIdentity(hostBundleID: nil, documentID: session, draft: hello)
        XCTAssertEqual(route(to: stoppedIn, in: now), .type(.sameSession))
    }

    // MARK: - Back in a field with text

    func testANamedDraftNeverFollowsFocusToALookalikeComposer() {
        for text in [nil, hello] {
            let stopped = field(messages, draft: text)
            let result = Delivery(text: "On my way", createdAt: made, destination: stopped, replacesDraft: UUID())
            XCTAssertEqual(result.route(in: stopped, handledID: nil, firstReturn: false, now: made), .type(.sameSession))
            XCTAssertEqual(result.route(in: field(messages, draft: text), handledID: nil, firstReturn: true, now: made), .offer)
        }
    }

    func testTheSameDraftInTheSameAppTypesIt() {
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(messages, draft: hello)), .type(.sameDraft))
    }

    func testAnotherDraftInTheSameAppOnlyOffersIt() {
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(messages, draft: other), firstReturn: true), .offer)
    }

    func testTheSameDraftInAnotherAppOnlyOffersIt() {
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(safari, draft: hello), firstReturn: true), .offer)
    }

    func testAnUnresolvedAppOnlyOffersIt() {
        XCTAssertEqual(route(to: field(nil, draft: hello), in: field(nil, draft: hello), firstReturn: true), .offer)
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(nil, draft: hello), firstReturn: true), .offer)
    }

    func testADraftThatWasThereIsNotMatchedByAnEmptyField() {
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(messages), firstReturn: true), .offer)
    }

    // MARK: - Back in an empty field

    func testTheFirstEmptyFieldOfTheAppTypesItForTenMinutes() {
        XCTAssertEqual(route(to: field(messages), in: field(messages), firstReturn: true, after: 599), .type(.firstEmptyReturn))
        XCTAssertEqual(route(to: field(messages), in: field(messages), firstReturn: true, after: 600), .offer)
    }

    func testALaterEmptyFieldOfTheAppOnlyOffersIt() {
        XCTAssertEqual(route(to: field(messages), in: field(messages), firstReturn: false), .offer)
    }

    func testAFieldThatGainedTextIsNotTheEmptyOneLeft() {
        XCTAssertEqual(route(to: field(messages), in: field(messages, draft: hello), firstReturn: true), .offer)
    }

    // MARK: - Fields that do not take prose

    func testAnAddressOrNumberFieldIsNeverTakenForTheDestination() {
        XCTAssertEqual(route(to: field(messages, draft: hello), in: field(messages, draft: hello), takesProse: false), .offer)
        XCTAssertEqual(route(to: field(messages), in: field(messages), firstReturn: true, takesProse: false), .offer)
    }

    func testStopTappedInAnAddressFieldStillTypesThere() {
        let session = UUID()
        XCTAssertEqual(route(to: field(messages, session: session), in: field(messages, session: session), takesProse: false),
                       .type(.sameSession))
    }

    // MARK: - First return

    /// Seconds are counted from when the text was ready.
    private func visit(_ host: String?, _ seconds: TimeInterval, session: UUID = UUID()) -> FieldVisit {
        FieldVisit(hostBundleID: host, documentID: session, at: made.addingTimeInterval(seconds))
    }

    private func firstReturn(to back: FieldVisit, visits: [FieldVisit], destinationHost: String? = "com.apple.MobileSMS",
                             stopped seconds: TimeInterval? = -10) -> Bool {
        Delivery(text: "x", createdAt: made, destination: field(destinationHost),
                 stoppedAt: seconds.map(made.addingTimeInterval))
            .isFirstReturn(to: field(back.hostBundleID, session: back.documentID), visits: visits)
    }

    func testOtherAppsSinceTheStopDoNotCount() {
        let back = visit(messages, 90)
        XCTAssertTrue(firstReturn(to: back, visits: [visit(messages, -30), visit(safari, -5), visit(safari, 20), back]))
    }

    func testAnotherFieldOfTheAppSinceTheTextWasReadyCounts() {
        let back = visit(messages, 90)
        XCTAssertFalse(firstReturn(to: back, visits: [visit(messages, -30), visit(messages, 20), back]))
    }

    /// Stop in one chat, then another chat's field while the text is still
    /// being written: the text is not typed into a field opened after that.
    func testAnotherFieldOfTheAppWhileTheTextWasWrittenCounts() {
        let back = visit(messages, 90)
        XCTAssertFalse(firstReturn(to: back, visits: [visit(messages, -30), visit(messages, -5), back]))
    }

    /// A start that opens the app puts the keyboard back in the field under a
    /// new session while the dictation records.
    func testSessionsOfTheAppBeforeTheStopDoNotCount() {
        let back = visit(messages, 90)
        XCTAssertTrue(firstReturn(to: back, visits: [visit(messages, -30), visit(messages, -28), visit(messages, -12), back]))
    }

    /// A call ended the dictation, or the launch recovery wrote it: nobody
    /// tapped Stop, so sessions count from when the text was ready.
    func testWithoutAStopSessionsCountFromWhenTheTextWasReady() {
        let back = visit(messages, 90)
        XCTAssertTrue(firstReturn(to: back, visits: [visit(messages, -5), back], stopped: nil))
        XCTAssertFalse(firstReturn(to: back, visits: [visit(messages, 5), back], stopped: nil))
    }

    /// The limit of the guess: the first field of the app after the stop is
    /// taken for the one left, whichever field it really is.
    func testTheFirstFieldOfTheAppAfterTheStopIsTakenForTheOneLeft() {
        let anotherChat = visit(messages, -5)
        XCTAssertTrue(firstReturn(to: anotherChat, visits: [visit(messages, -30), anotherChat]))
    }

    func testASessionInAnAppThatCouldNotBeNamedCounts() {
        let back = visit(messages, 90)
        XCTAssertFalse(firstReturn(to: back, visits: [visit(nil, 20), back]))
    }

    func testAListTooShortToReachBackIsNotAFirstReturn() {
        let back = visit(messages, 90)
        let elsewhere = (1..<SharedStore.fieldVisitLimit).map { visit(safari, TimeInterval($0)) }
        XCTAssertFalse(firstReturn(to: back, visits: elsewhere + [back]))
        XCTAssertTrue(firstReturn(to: back, visits: [visit(safari, -11)] + elsewhere.dropFirst() + [back]))
    }

    func testWithoutADestinationAppNothingIsAFirstReturn() {
        let back = visit(messages, 90)
        XCTAssertFalse(firstReturn(to: back, visits: [back], destinationHost: nil))
        XCTAssertFalse(Delivery(text: "x", createdAt: made, destination: nil)
            .isFirstReturn(to: field(messages, session: back.documentID), visits: [back]))
    }

    // MARK: - Handled, old, unaddressed

    func testAHandledResultIsLeftAlone() {
        let session = UUID()
        let here = field(messages, session: session)
        let result = Delivery(text: "x", createdAt: made, destination: here)
        XCTAssertEqual(result.route(in: here, handledID: result.id, firstReturn: true, now: made), .leave)
        XCTAssertEqual(result.route(in: here, handledID: UUID(), firstReturn: true, now: made), .type(.sameSession))
        XCTAssertFalse(result.isPending(handledID: result.id, now: made))
    }

    func testItWaitsForAnHour() {
        let destination = field(messages, draft: hello)
        XCTAssertEqual(route(to: destination, in: field(messages, draft: hello), after: 3599), .type(.sameDraft))
        XCTAssertEqual(route(to: destination, in: field(safari), after: 3599), .offer)
        XCTAssertEqual(route(to: destination, in: field(messages, draft: hello), after: 3600), .leave)
        XCTAssertEqual(route(to: destination, in: field(safari), after: 3600), .leave)
        let result = Delivery(text: "x", createdAt: made, destination: destination)
        XCTAssertTrue(result.isPending(handledID: nil, now: made.addingTimeInterval(3599)))
        XCTAssertFalse(result.isPending(handledID: nil, now: made.addingTimeInterval(3600)))
    }

    func testAnUnaddressedResultCannotTypeIntoTheNextKeyboard() {
        XCTAssertEqual(route(to: nil, in: field(messages), after: 0), .leave)
        XCTAssertEqual(route(to: nil, in: field(messages), after: 119), .leave)
        XCTAssertFalse(Delivery(text: "x", createdAt: made, destination: nil)
            .isPending(handledID: nil, now: made.addingTimeInterval(120)))
    }

    func testActionButtonUsesOnlyTheSessionAlreadyOpenForThisRecording() throws {
        let suite = "action-field-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SharedStore(defaults: defaults)
        let origin = UUID()
        store.noteActionField(host: messages, session: UUID(), entered: made.addingTimeInterval(1), recordingStartedAt: made)
        XCTAssertNil(store.actionField(for: made))
        store.noteActionField(host: messages, session: origin, entered: made.addingTimeInterval(-1), recordingStartedAt: made)
        XCTAssertEqual(store.actionField(for: made), field(messages, session: origin))
        XCTAssertNil(store.actionField(for: made.addingTimeInterval(1)))
        let result = Delivery(text: "x", createdAt: made, destination: store.actionField(for: made), stoppedAt: made)
        XCTAssertEqual(result.route(in: field(messages, session: origin), handledID: nil, firstReturn: false, now: made), .type(.sameSession))
        XCTAssertEqual(result.route(in: field(messages), handledID: nil, firstReturn: true, now: made), .offer)
    }

    // MARK: - Drafts and commands

    func testADraftFingerprintIsTheTextNotWhereTheCursorIs() {
        XCTAssertNil(Draft.fingerprint(before: nil, after: nil))
        XCTAssertNil(Draft.fingerprint(before: "", after: ""))
        XCTAssertEqual(Draft.fingerprint(before: "Hello ", after: "there"), Draft.fingerprint(before: "Hel", after: "lo there"))
        XCTAssertNotEqual(Draft.fingerprint(before: "Hello", after: nil), Draft.fingerprint(before: "Hello ", after: nil))
        // FNV-1a's published 64-bit vector for "a": the keyboard and the app
        // must compute the same value in separate processes.
        XCTAssertEqual(Draft.fingerprint(before: "a", after: nil), "af63dc4c8601ec8c")
    }

    func testACommandCarriesItsFieldOnlyWhenItKnowsOne() throws {
        XCTAssertNil(KeyboardCommand(action: .start).field)
        let here = field("com.apple.reminders", draft: hello)
        let sent = try JSONDecoder().decode(KeyboardCommand.self,
                                            from: JSONEncoder().encode(KeyboardCommand(action: .stop, field: here)))
        XCTAssertEqual(sent.field, here)
        XCTAssertEqual(sent.hostBundleID, "com.apple.reminders")
        XCTAssertNil(sent.surroundingText)
    }

    /// The writing model gets the text a keyboard read around the cursor,
    /// cut to what it reads, so the App Group holds no more of the field.
    func testACommandCarriesTheTextAroundTheCursor() throws {
        let long = String(repeating: "a", count: 290) + " we need to "
        let around = SurroundingText(keyboardBefore: long, after: "by Friday. " + String(repeating: "b", count: 200),
                                     fieldHasText: true)
        let sent = try JSONDecoder().decode(KeyboardCommand.self, from: JSONEncoder().encode(
            KeyboardCommand(action: .stop, field: field(messages, draft: hello), surroundingText: around)))
        XCTAssertEqual(sent.surroundingText?.before.count, 300)
        XCTAssertTrue(sent.surroundingText?.before.hasSuffix(" we need to ") == true)
        XCTAssertEqual(sent.surroundingText?.after.count, 100)
        XCTAssertTrue(sent.surroundingText?.after.hasPrefix("by Friday.") == true)
    }

    /// A host that shows a keyboard none of a field with text (a web view)
    /// gets the text as written; an empty field, or part of one, is fitted.
    func testAKeyboardFitsOnlyToTextItCanSee() {
        XCTAssertNil(SurroundingText(keyboardBefore: nil, after: nil, fieldHasText: true))
        XCTAssertNil(SurroundingText(keyboardBefore: "", after: "", fieldHasText: true))
        XCTAssertEqual(SurroundingText(keyboardBefore: nil, after: nil, fieldHasText: false)?.fitted("hello there"),
                       "Hello there")
        // Only the last sentence shown: its end, next to the cursor, decides.
        XCTAssertEqual(SurroundingText(keyboardBefore: "and then we", after: nil, fieldHasText: true)?
            .fitted("ship it"), " ship it")
        XCTAssertEqual(SurroundingText(keyboardBefore: "Done.", after: "Thanks", fieldHasText: true)?
            .fitted("see you then."), " See you then. ")
    }

    /// A written text that continues the sentence before it starts in
    /// lowercase, on the iPhone and the Mac alike; a name, "I" or an
    /// acronym keeps its capitals, and after a closed sentence it stays
    /// capitalized.
    func testTheWrittenTextContinuesASentenceInLowercase() {
        let noted = SurroundingText(before: "The build is green. Noted", after: "")
        XCTAssertEqual(noted.fitted("And I'll ship it tomorrow."), " and I'll ship it tomorrow.")
        XCTAssertEqual(noted.fitted("I'll ship it tomorrow."), " I'll ship it tomorrow.")
        XCTAssertEqual(noted.fitted("Priya will ship it."), " Priya will ship it.")
        XCTAssertEqual(noted.fitted("IT will ship it."), " IT will ship it.")
        XCTAssertEqual(noted.fitted("Will ship it."), " Will ship it.")
        XCTAssertEqual(SurroundingText(before: "Sure,", after: "").fitted("The venue works."), " the venue works.")
        XCTAssertEqual(SurroundingText(before: "Noted. ", after: "").fitted("and I'll ship it."), "And I'll ship it.")
        XCTAssertEqual(SurroundingText(before: "Noted.", after: "").fitted("And I'll ship it."), " And I'll ship it.")
        XCTAssertEqual(SurroundingText(before: "Noted\n", after: "").fitted("And I'll ship it."), "And I'll ship it.")
        XCTAssertEqual(SurroundingText(before: "", after: "").fitted("And I'll ship it."), "And I'll ship it.")
        XCTAssertEqual(noted.fitted("A/B test it."), " A/B test it.")
        XCTAssertEqual(noted.fitted("A test, then."), " a test, then.")
        XCTAssertEqual(SurroundingText(before: "# Project status", after: "").fitted("The build is green."),
                       "\nThe build is green.")
        XCTAssertEqual(SurroundingText(before: "> Previous quote", after: "").fitted("This is a separate paragraph."),
                       "\n\nThis is a separate paragraph.")
    }

    /// `#` opens a tag or number only at the start of a word; after a word
    /// it ends the word ("C#"), and what follows gets its space.
    func testAHashOpensOnlyAtTheStartOfAWord() {
        func fit(_ before: String, _ text: String, after: String = "") -> String {
            SurroundingText(before: before, after: after).fitted(text)
        }
        XCTAssertEqual(fit("I use C#", "daily"), " daily")
        XCTAssertEqual(fit("issue #", "42"), "42")
        XCTAssertEqual(fit("#", "daily"), "daily")
        XCTAssertEqual(fit("(#", "daily"), "daily")
        XCTAssertEqual(fit("I use ", "C#", after: "daily"), "C# ")
        XCTAssertEqual(fit("tag \"#", "daily"), "daily")
        XCTAssertEqual(fit("He said \"C#\"", "daily"), " daily")
        XCTAssertEqual(fit("He said \"#\"", "daily"), " daily")
        XCTAssertEqual(fit("issue ", "#", after: "42"), "#")
    }

    /// In a document, a line break the written text asks for goes in at the
    /// end of a finished line, a greeting, a sign-off line, a title or a
    /// list's entry, and nowhere without one. In a chat, a code editor, a one-line field, mid-sentence or
    /// mid-line the text goes on the same line, and without a readable field
    /// it goes in without the break. A chat keeps the layout's own breaks.
    func testAWrittenTextStartsANewLineOnlyWhereTheFieldTakesIt() {
        func fit(_ before: String, _ text: String, after: String = "", _ kind: FieldKind? = .document) -> String {
            SurroundingText(before: before, after: after, kind: kind).fitted(text)
        }
        XCTAssertEqual(fit("Hi Priya,", "\n\nThanks for the deck."), "\n\nThanks for the deck.")
        XCTAssertEqual(fit("Hi Priya,", "Thanks for the deck."), " Thanks for the deck.")
        XCTAssertEqual(fit("Hi Priya,\n\nThe venue is booked.", "\n\nThanks, Arun."), "\n\nThanks, Arun.")
        XCTAssertEqual(fit("Hi Priya,\n\nThe venue is booked.\n\nThanks,", "\nArun"), "\nArun")
        XCTAssertEqual(fit("Hi Priya,", "\n\nThanks for the deck.", nil), " Thanks for the deck.")
        XCTAssertEqual(fit("Please call", "Alice tomorrow."), " Alice tomorrow.")
        XCTAssertEqual(fit("Vendor call", "they can deliver by March."), " they can deliver by March.")
        XCTAssertEqual(fit("Groceries:\n- Milk", "- Eggs", .chat), "\n- Eggs")
        XCTAssertEqual(fit("Groceries:\n- Milk", "- Eggs", .code), " - Eggs")
        XCTAssertEqual(fit("Groceries:\n- Milk", "- Eggs", .singleLine), " - Eggs")
        XCTAssertEqual(fit("Agenda:", "\n\nBudget review"), "\n\nBudget review")
        XCTAssertEqual(fit("Vendor call", "\nThey can deliver by March."), "\nThey can deliver by March.")
        XCTAssertEqual(fit("Packing\nPassport\nCharger", "\n\nSunscreen"), "\nSunscreen")
        XCTAssertEqual(fit("Monday: done.\nTuesday: done.", "\n\nWednesday: done."), "\nWednesday: done.")
        XCTAssertEqual(fit("Hi Priya,", "\n\nThanks.", .chat), " Thanks.")
        XCTAssertEqual(fit("// Retries the upload.", "\nThen it gives up.", .code), " Then it gives up.")
        XCTAssertEqual(fit("Done.", "\nNext.", .singleLine), " Next.")
        XCTAssertEqual(fit("Done.", "\nNext.", nil), " Next.")
        XCTAssertEqual(fit("# Status", "Green.", .singleLine), " Green.")
        XCTAssertEqual(fit("We need to", "\n\nCall the venue."), " Call the venue.")
        XCTAssertEqual(fit("Meeting with", "\nRahul tomorrow."), " Rahul tomorrow.")
        XCTAssertEqual(fit("I called him,", "\n\nHe agreed."), " he agreed.")
        XCTAssertEqual(fit("Done.", "\nand then more."), " And then more.")
        XCTAssertEqual(fit("First point.", "\n\nNew idea.", after: " Second point."), " New idea.")
        XCTAssertEqual(fit("Hi Priya,\n", "\n\nThanks."), "Thanks.")
        XCTAssertEqual(LineStart.dropped(from: "\n\nThanks."), "Thanks.")
    }

    func testAHandledResultForgetsWhatItsFieldHeld() {
        let result = Delivery(text: "On my way", createdAt: made, destination: field(messages, draft: hello),
                              stoppedAt: made)
        let kept = result.forgettingDraft()
        XCTAssertNil(kept.destination?.draft)
        XCTAssertEqual(kept.destination?.hostBundleID, messages)
        XCTAssertEqual(kept.destination?.documentID, result.destination?.documentID)
        XCTAssertEqual(kept.id, result.id)
        XCTAssertEqual(kept.text, result.text)
        XCTAssertEqual(kept.stoppedAt, made)
        XCTAssertEqual(kept.forgettingDraft(), kept)
    }

    /// A snapshot written by a build before destinations still decodes, and
    /// its result has none.
    func testASnapshotFromAnOlderBuildDecodes() throws {
        let json = """
        {"phase":"warm","meetingActive":false,
         "delivery":{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Hello",
                     "createdAt":1000000,"hostBundleID":"com.apple.MobileSMS"}}
        """
        let snapshot = try JSONDecoder().decode(SessionSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.delivery?.text, "Hello")
        XCTAssertNil(snapshot.delivery?.destination)
        XCTAssertNil(snapshot.delivery?.stoppedAt)
        XCTAssertNil(snapshot.field)
        XCTAssertNil(snapshot.draft)
        XCTAssertNil(snapshot.delivery?.replacesDraft)
        XCTAssertNil(snapshot.writingDrafts)
        // A kept-draft report from an older keyboard claims the draft stayed.
        let report = try JSONDecoder().decode(KeptDraftReport.self, from: Data("""
            {"draftID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","reason":"no written text came","at":1000000}
            """.utf8))
        XCTAssertTrue(report.isDraftInField)
    }

    // MARK: - Drafts

    /// The draft and the written text that names it reach the keyboard as
    /// the app wrote them, and a handled result still names its draft.
    func testADraftAndTheTextReplacingItRoundTrip() throws {
        let destination = field(messages, draft: hello)
        let draft = Delivery(text: "see you at noon", createdAt: made, destination: destination)
        let written = Delivery(text: "See you at noon.", createdAt: made, destination: destination,
                               stoppedAt: made, replacesDraft: draft.id)
        let sent = SessionSnapshot(phase: .processing, delivery: written, draft: draft, writingDrafts: [draft.id])
        let read = try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(sent))
        XCTAssertEqual(read, sent)
        XCTAssertEqual(read.delivery?.replacesDraft, draft.id)
        XCTAssertEqual(written.forgettingDraft().replacesDraft, draft.id)
    }

    /// A keyboard types a draft only while it is fresh, so it never types
    /// one after the app stopped waiting and sent the written text alone.
    func testADraftIsTypedOnlyWithinItsWindowWhichEndsBeforeTheAppStopsWaiting() {
        let draft = Delivery(text: "see you", createdAt: made, destination: field(messages))
        XCTAssertTrue(draft.isFreshDraft(now: made.addingTimeInterval(0.1)))
        XCTAssertFalse(draft.isFreshDraft(now: made.addingTimeInterval(Delivery.draftWindow)))
        XCTAssertFalse(draft.isFreshDraft(now: made.addingTimeInterval(-1)), "a clock that went back")
        XCTAssertLessThan(Delivery.draftWindow, Delivery.draftWait)
    }
}
