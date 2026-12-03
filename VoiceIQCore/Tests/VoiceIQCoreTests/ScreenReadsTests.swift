import XCTest
@testable import VoiceIQCore

final class ScreenReadsTests: XCTestCase {
    private let mail = FrontWindow(id: 1, title: "Compose - Gmail")
    private let ticket = FrontWindow(id: 1, title: "PAY-3187 - Jira")
    private let chat = FrontWindow(id: 2, title: "#payments - Slack")
    private let files = FrontWindow(id: 3, title: "Invoices")

    /// A dictation's windows on a clock: each `fronts` entry puts a window,
    /// showing `text`, in front from `at` on. Every read takes `readTakes`.
    /// Its picture is taken 0.2 s after it is asked for and shows what is in
    /// front then; the read fails when that is no longer what it was asked
    /// for. Returns what was kept and which windows were read when.
    private func watch(_ fronts: [(at: Double, window: FrontWindow?, text: String)], until end: Double,
                       readTakes: Double = 0.4, limit: Int = 6) -> (reads: ScreenReads, asked: [(at: Double, window: FrontWindow)]) {
        var reads = ScreenReads(limit: limit)
        var asked: [(at: Double, window: FrontWindow)] = []
        var running: (window: FrontWindow, text: String, done: Double)?
        func front(_ time: Double) -> (at: Double, window: FrontWindow?, text: String)? { fronts.last { $0.at <= time } }
        for step in 0...Int(end / 0.25) {
            let time = Double(step) * 0.25
            if let read = running, read.done <= time {
                reads.finished(read.window, text: read.text, at: read.done)
                running = nil
            }
            if let window = reads.tick(front: front(time)?.window, at: time) {
                asked.append((time, window))
                let shown = front(time + 0.2)
                running = (window, reads.isReading(shown?.window) ? shown?.text ?? "" : "", time + readTakes)
            }
        }
        return (reads, asked)
    }

    func testTheWindowInFrontAtTheStartIsReadAtOnceAndOnlyOnce() {
        let watched = watch([(0, mail, "Hi Meenal,")], until: 30)

        XCTAssertEqual(watched.asked.map(\.at), [0])
        XCTAssertEqual(watched.reads.texts, ["Hi Meenal,"])
    }

    func testATabThatStaysInFrontIsReadAndAWindowPassedThroughIsNot() {
        let watched = watch([(0, mail, "Hi Meenal,"), (2, chat, "Ioana 10:42"), (2.25, ticket, "Assignee Thirunavukkarasu Vel"),
                             (5, mail, "Hi Meenal,")], until: 8)

        XCTAssertEqual(watched.asked.map(\.window).prefix(2), [mail, ticket])
        XCTAssertEqual(watched.asked[1].at, 2.75, "half a second after the tab came to the front")
        XCTAssertEqual(watched.reads.texts, ["Hi Meenal,", "Assignee Thirunavukkarasu Vel"])
    }

    func testGoingBackAndForthKeepsEachPageOnceWithTheTargetFirst() {
        let watched = watch([(0, mail, "Hi Meenal,"), (2, ticket, "Assignee Thirunavukkarasu Vel"), (4, mail, "Hi Meenal,"),
                             (6, chat, "Ioana 10:42"), (8, mail, "Hi Meenal,"), (10, ticket, "Assignee Thirunavukkarasu Vel"),
                             (12, mail, "Hi Meenal,")], until: 14)

        XCTAssertEqual(watched.reads.texts, ["Hi Meenal,", "Ioana 10:42", "Assignee Thirunavukkarasu Vel"])
        XCTAssertEqual(watched.asked.filter { $0.window == mail }.count, 1, "the target is read once")
    }

    func testTheOldestLookupMakesRoomAndTheTargetStays() {
        let watched = watch([(0, mail, "target"), (2, ticket, "first"), (4, chat, "second"), (6, files, "third")],
                            until: 8, limit: 3)

        XCTAssertEqual(watched.reads.texts, ["target", "second", "third"])
    }

    func testAScrolledPageIsReadAgainAndKeepsWhatBothViewsShowed() {
        let top = (1...20).map { "step \($0)" }.joined(separator: "\n")
        let scrolled = (15...34).map { "step \($0)" }.joined(separator: "\n")
        let watched = watch([(0, mail, "target"), (2, chat, top), (5, chat, scrolled), (9, mail, "target")], until: 10)

        XCTAssertEqual(watched.reads.texts.count, 2)
        XCTAssertEqual(watched.reads.texts[1].components(separatedBy: "\n"), (1...34).map { "step \($0)" })
    }

    func testAPageThatStaysTheSameIsReadLessAndLessOften() {
        let watched = watch([(0, mail, "target"), (1, chat, "Ioana 10:42")], until: 61)

        // Each read takes 0.4 s; the rests after them are 2, 2, 2, 4, 8 and 16 s.
        XCTAssertEqual(watched.asked.filter { $0.window == chat }.map(\.at), [1.5, 4, 6.5, 9, 13.5, 22, 38.5])
    }

    func testATitleThatChangesOverTheSameTextIsNotAnotherPage() {
        let text = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let fronts = (0..<60).map { (at: 1 + Double($0), window: Optional(FrontWindow(id: 2, title: "(\($0)) Inbox")), text: text) }
        let watched = watch([(0, mail, "target")] + fronts, until: 61)

        XCTAssertEqual(watched.reads.texts, ["target", text])
        XCTAssertLessThanOrEqual(watched.asked.count, 8, "left alone for longer each time")
    }

    func testOnlyAPageNotHeldYetAndBegunJustNowIsWorthWaitingFor() {
        var reads = ScreenReads()
        XCTAssertEqual(reads.tick(front: mail, at: 0), mail)
        reads.finished(mail, text: "target", at: 0.4)
        XCTAssertNil(reads.tick(front: chat, at: 1))
        XCTAssertFalse(reads.waitsForRead(at: 1))

        XCTAssertEqual(reads.tick(front: chat, at: 1.5), chat)
        XCTAssertTrue(reads.waitsForRead(at: 1.7))
        XCTAssertFalse(reads.waitsForRead(at: 3.5), "a read this slow will not arrive in time")
        reads.finished(chat, text: "Ioana 10:42", at: 1.9)
        XCTAssertFalse(reads.waitsForRead(at: 1.9))

        XCTAssertEqual(reads.tick(front: chat, at: 4), chat, "read again in case it was scrolled")
        XCTAssertFalse(reads.waitsForRead(at: 4.1))
    }

    func testAReadThatFailsKeepsNothing() {
        var reads = ScreenReads()
        XCTAssertEqual(reads.tick(front: chat, at: 0), chat)
        reads.finished(chat, text: "", at: 0.4)

        XCTAssertEqual(reads.texts, [])
    }

    func testAWindowIsALookupWhenNoneCouldBeReadAtTheStart() {
        let watched = watch([(0, nil, ""), (1, chat, "Ioana 10:42")], until: 3)

        XCTAssertEqual(watched.asked.first?.at, 1.5, "not read at once, as the target is")
        XCTAssertEqual(watched.reads.texts, ["", "Ioana 10:42"])
    }

    func testATabBesideTheTargetIsNeverAddedToItsPage() {
        let shared = (1...12).map { "menu \($0)" }.joined(separator: "\n")
        let watched = watch([(0, mail, shared + "\nHi Meenal,"), (2, ticket, shared + "\nbooked on the 7am truck")], until: 4)

        XCTAssertEqual(watched.reads.texts, [shared + "\nHi Meenal,", "booked on the 7am truck"])
    }

    func testATargetReadLateIsNotAddedToATabThatSharesItsLines() {
        let shared = (1...12).map { "menu \($0)" }.joined(separator: "\n")
        let watched = watch([(0, mail, ""), (2, ticket, shared + "\nbooked on the 7am truck"), (5, mail, shared + "\nHi Meenal,")], until: 8)

        XCTAssertEqual(watched.reads.texts, [shared + "\nHi Meenal,", shared + "\nbooked on the 7am truck"])
    }

    func testAnotherTabOfAWindowWithARestlessTitleIsStillRead() {
        let text = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let inbox = (0..<30).map { (at: 1 + Double($0), window: Optional(FrontWindow(id: 2, title: "(\($0)) Inbox")), text: text) }
        let other = FrontWindow(id: 2, title: "PAY-3187 - Jira")
        let watched = watch([(0, mail, "target")] + inbox + [(31, other, "Assignee Thirunavukkarasu Vel")], until: 33)

        XCTAssertEqual(watched.asked.last?.window, other)
        XCTAssertEqual(watched.asked.last?.at, 31.5)
    }

    func testAWindowWhoseTitleNeverRestsIsReadOnceItHasBeenInFront() {
        let spinner = (0..<40).map { (at: 1 + Double($0) * 0.25, window: Optional(FrontWindow(id: 2, title: "build \($0)")), text: "make: done") }
        let watched = watch([(0, mail, "target")] + spinner, until: 11)

        XCTAssertEqual(watched.asked.dropFirst().first?.at, 1.5)
        XCTAssertEqual(watched.reads.texts, ["target", "make: done"])

        let dictatedInto = watch(spinner.map { ($0.at - 1, $0.window, $0.text) }, until: 10)
        XCTAssertEqual(dictatedInto.asked.map(\.at), [0], "the target is read once, whatever its title does")
        XCTAssertEqual(dictatedInto.reads.texts, ["make: done"])
    }

    func testTabsPassedThroughInUnderHalfASecondAreNotRead() {
        let tabs = ["Health portal", "Bank", "Payslips", "Inbox", "PAY-3187 - Jira"].enumerated().map {
            (at: 2 + Double($0.offset) * 0.3, window: Optional(FrontWindow(id: 1, title: $0.element)), text: $0.element)
        }
        let watched = watch([(0, mail, "target")] + tabs, until: 6)

        XCTAssertEqual(watched.reads.texts, ["target", "PAY-3187 - Jira"])
        XCTAssertEqual(watched.asked[1].at, 3.75, "half a second after the last tab came to the front")
    }

    func testChatsWithShortNamesAreEachKept() {
        let chats = ["Anna", "John", "Ravi"].enumerated().map {
            (at: 2 + Double($0.offset) * 2, window: Optional(FrontWindow(id: 2, title: "\($0.element) - Slack")), text: "\($0.element) 10:42")
        }
        XCTAssertEqual(watch([(0, mail, "target")] + chats, until: 8).reads.texts, ["target", "Anna 10:42", "John 10:42", "Ravi 10:42"])
    }

    func testADocumentWhoseTitleDiffersOnlyInItsNumberIsReadSoonAndACountIsNot() {
        let first = FrontWindow(id: 3, title: "Invoice 77231.pdf"), second = FrontWindow(id: 3, title: "Invoice 77232.pdf")
        let watched = watch([(0, mail, "target"), (1, first, "Rasmussen Logistics ApS"), (40, second, "Kowalczyk Brand")], until: 42)
        XCTAssertEqual(watched.asked.last?.at, 40.5)
        XCTAssertEqual(watched.reads.texts, ["target", "Rasmussen Logistics ApS\nKowalczyk Brand"])

        let third = FrontWindow(id: 3, title: "Invoice 77233.pdf")
        let flipped = watch([(0, mail, "target"), (1, first, "Rasmussen Logistics ApS"), (40, second, "Kowalczyk Brand"),
                             (40.25, third, "Halvorsen AS")], until: 42)
        XCTAssertEqual(flipped.asked.last?.at, 40.75, "half a second after the last of them came to the front")

        let inbox = (0..<60).map { (at: 1 + Double($0), window: Optional(FrontWindow(id: 2, title: "(\($0)) Inbox")), text: "Ioana 10:42") }
        let counted = watch([(0, mail, "target")] + inbox, until: 61)
        XCTAssertLessThanOrEqual(counted.asked.count, 9, "at most one read more than under a title that stays")
    }

    func testATabOfTheWindowDictatedIntoHoldsOnlyWhatTheTargetDoesNotShow() {
        let sidebar = (1...50).map { "channel \($0)" }.joined(separator: "\n")
        let chatA = FrontWindow(id: 2, title: "#payments - Slack"), chatB = FrontWindow(id: 2, title: "Kalaivani - Slack")
        let watched = watch([(0, chatA, sidebar + "\nIoana 10:42"), (2, chatB, sidebar + "\nKalaivani Sundaresan 10:44")], until: 4)

        XCTAssertEqual(watched.reads.texts, [sidebar + "\nIoana 10:42", "Kalaivani Sundaresan 10:44"])

        // A line the prompt does not send of a long target is the tab's too.
        let doc = FrontWindow(id: 1, title: "Q4 vendors - Sheets"), directory = FrontWindow(id: 1, title: "Team directory - Sheets")
        for rows in [100, 250] {
            let sheet = (1...rows).map { "row \($0) of the vendor sheet, with its amount, owner, due date and status" }
            let reads = watch([(0, doc, (sheet + ["Kalaivani Sundaresan"]).joined(separator: "\n")),
                               (3, directory, "Team directory\nKalaivani Sundaresan\nFinance"), (7, doc, "")], until: 12).reads
            XCTAssertEqual(reads.texts.last, "Team directory\nKalaivani Sundaresan\nFinance", "\(rows) rows")
            // Settled, so the name goes out as a pair: only "Kalivani" was said.
            XCTAssertTrue(PromptV1.screenContext(reads.texts, spoken: "Ask Kalivani to send the invoice.")?.contains("RAW's \"Kalivani\" is Kalaivani.") == true,
                          "\(rows) rows")
        }
    }

    func testTheWindowDictatedIntoUnderAnotherTitleIsNotALookup() {
        let edited = FrontWindow(id: 1, title: "Compose (Draft saved) - Gmail")
        let watched = watch([(0, mail, "Hi Meenal,\nSend"), (3, edited, "Hi Meenal,\nSend")], until: 40)

        XCTAssertEqual(watched.reads.texts, ["Hi Meenal,\nSend"])
        XCTAssertEqual(watched.asked.map(\.at), [0, 3.5], "read once more to see it is the same window, then left alone")
    }

    func testTheWindowDictatedIntoWhoseTitleTicksIsNotALookupOfItselfWhenTheSpeakerComesBack() {
        let notes = FrontWindow(id: 2, title: "Notes")
        for start in [["agent started"], (1...200).map { "line \($0) of the agent's output, long enough to fill a row of this window" }] {
            let agent = (0..<240).map { tick -> (at: Double, window: FrontWindow?, text: String) in
                let second = Double(tick) / 4
                let text = (start + (0..<(tick / 2)).map { "step \($0)" }).joined(separator: "\n")
                return (second, FrontWindow(id: 1, title: "agent — \(Int(second))s"), text)
            }
            let fronts = agent.filter { $0.at < 3 || $0.at >= 6 } + [(3, notes, "Kalaivani Sundaresan")]
            let watched = watch(fronts.sorted { $0.at < $1.at }, until: 60)

            XCTAssertEqual(watched.asked.count, 2, "the target once at the start, the other window once")
            XCTAssertEqual(watched.reads.texts.count, 2)
        }
    }

    func testAPageTooLongToHoldIsNotReadWithoutRest() {
        let long = (1...400).map { "row \($0) of a sheet that is longer than a page may be" }.joined(separator: "\n")
        let watched = watch([(0, mail, "target"), (1, chat, long)], until: 61)

        XCTAssertLessThanOrEqual(watched.reads.texts[1].count, 12_000)
        XCTAssertLessThanOrEqual(watched.asked.count, 8, "left alone for longer each time, like any page that stays the same")

        let scrolled = watch([(0, mail, "target"), (1, chat, long + "\nKalaivani Sundaresan"), (4, chat, "Kalaivani Sundaresan")], until: 8)
        XCTAssertEqual(scrolled.reads.texts[1].components(separatedBy: "\n").last, "Kalaivani Sundaresan", "a line the limit dropped comes back")
    }

    func testAWindowLookedAtStaysALookupWhenTheTargetCouldNotBeRead() {
        let fronts: [(at: Double, window: FrontWindow?, text: String)] = [
            (0, mail, ""), (2, chat, "Ioana 10:42"), (5, mail, "Hi Meenal,"),
        ]
        XCTAssertEqual(watch(fronts, until: 4).reads.texts, ["", "Ioana 10:42"])
        XCTAssertEqual(watch(fronts, until: 9).reads.texts, ["Hi Meenal,", "Ioana 10:42"], "read once it is back in front")
    }

    func testAFewNewLinesOnAPageAreKept() {
        let list = (1...20).map { "contact \($0)" }.joined(separator: "\n")
        let watched = watch([(0, mail, "target"), (1, chat, list + "\nNo contact selected"),
                             (3, chat, list + "\nKalaivani Sundaresan")], until: 8)
        XCTAssertEqual(watched.reads.texts[1].components(separatedBy: "\n").suffix(2), ["No contact selected", "Kalaivani Sundaresan"])
    }

    // MARK: - The prompt's share of each window

    private func page(_ name: String, lines: Int) -> String {
        (1...lines).map { "\(name)-\($0) is the name on this line of the window" }.joined(separator: "\n")
    }

    private func screenLines(_ captures: [String], spoken: String = "") -> [String] {
        // The window dictated into is the last block of the prompt and the first capture.
        let prompt = PromptV1.screenNames(captures, spoken: spoken) ?? ""
        return prompt.components(separatedBy: "<screen>\n").dropFirst().reversed().flatMap {
            $0.components(separatedBy: "\n</screen>")[0].components(separatedBy: "\n")
        }
    }

    private func characters(_ lines: [String], from name: String) -> Int {
        lines.filter { $0.hasPrefix(name) }.reduce(0) { $0 + $1.count + 1 }
    }

    func testTheWindowDictatedIntoGetsTwiceALookupsShareWithinTheLimit() {
        let lines = screenLines([page("target", lines: 400), page("older", lines: 400), page("newer", lines: 400)],
                                spoken: "it is older 1 or newer 1")

        XCTAssertEqual(characters(lines, from: "target"), 3_000, accuracy: 60)
        XCTAssertEqual(characters(lines, from: "older"), 1_500, accuracy: 60)
        XCTAssertEqual(characters(lines, from: "newer"), 1_500, accuracy: 60)
        XCTAssertLessThanOrEqual(lines.reduce(0) { $0 + $1.count + 1 }, PromptV1.screenTextLimit)
    }

    func testAShortWindowHandsTheRestOfItsShareToTheOthers() {
        let lines = screenLines([page("target", lines: 5), page("lookup", lines: 900)], spoken: "see lookup 1")

        XCTAssertEqual(lines.filter { $0.hasPrefix("target") }.count, 5)
        XCTAssertGreaterThan(characters(lines, from: "lookup"), 5_700)
    }

    func testAWindowLookedAtIsSentAsItsNamesAndIdentifiers() {
        let chat = """
        Jordan Pierce  9:02 AM
        WH-55102-K is booked on tomorrow's 7am truck from Apapa, paperwork attached (see Clause 14.3(b)).
        the driver is Dr. Folasade Adeyemi-Cole and the log is in ~/logs/dispatch_2026-11.csv
        """

        XCTAssertEqual(screenLines(["The mail being written", chat], spoken: "The order is WH 55102K."), [
            "The mail being written",
            "Jordan Pierce",
            "WH-55102-K (RAW's \"WH 55102K\" is this); 7am; Apapa; Clause 14.3(b)",
            "Dr. Folasade Adeyemi-Cole; ~/logs/dispatch_2026-11.csv",
        ])
    }

    func testASmallWordBetweenTwoNamesAndASaidNumberAfterOneStayWithThem() {
        let lines = screenLines(["target", "painted by Leonardo da Vinci and Raphael for the Bank of Baroda\nVilla Rosa 12 or Rua das Flores 118, Apt 3B from 3 pm"],
                                spoken: "It was painted by Leonardo, and the flat is at Rua das Flores 118.")

        XCTAssertEqual(lines, ["target", "Leonardo da Vinci; Raphael; Bank of Baroda", "Villa Rosa; Rua das Flores 118, Apt 3B"])
    }

    func testANameIsSentOnceHoweverOftenTheWindowsShowIt() {
        let lines = screenLines(["Kiran Rao", "reply from Kiran Rao\nKiran Rao and Varun Mehta", "Varun Mehta wrote"],
                                spoken: "Please ask Varun today.")

        XCTAssertEqual(lines, ["Kiran Rao", "Varun Mehta"])
    }

    func testAnIdentifierSaysWhatWasHeardInItsPlace() {
        let code = "dlt_template_id: string\nsignIn(user)\nVoiceNotesKit-Release\nfeat/retry-budget-v2"
        let heard = "Add the DLT Template ID field, then sign in and build VoiceNotesKit release on feat/retry-budget-v2."

        XCTAssertEqual(screenLines(["target", code], spoken: heard), [
            "target",
            "dlt_template_id (RAW's \"DLT Template ID\" is this)",
            "signIn(user)",
            "VoiceNotesKit-Release (RAW's \"VoiceNotesKit release\" is this)",
            "feat/retry-budget-v2",
        ])
    }

    func testAWindowThatNamesNothingSaidIsLeftOut() {
        let music = "Search\nLibrary\nPaper Lanterns  Mira Castellanos  3:47\nPlay"
        let chat = "Kalaivani Sundaresan  9:02 AM\nsent the purchase order"

        // "search" and "play" were said; so is every window's menu.
        XCTAssertEqual(screenLines(["target", music], spoken: "Search for the order and play it back to Kalivani."), ["target"])
        XCTAssertEqual(screenLines(["target", music, chat], spoken: "Search for the order and play it back to Kalivani."),
                       ["target", "Kalaivani Sundaresan"])
        // A name that opens a sentence has only its sound to go by.
        XCTAssertEqual(screenLines(["target", music, chat], spoken: "Play it back. Kalivani will send the order."),
                       ["target", "Kalaivani Sundaresan"])
        XCTAssertEqual(screenLines(["target", "Sound\nLibrary\nSender"], spoken: "Send the order. Library hours are on it."), ["target"])
        XCTAssertEqual(screenLines(["target", "Sandhya Bharadwaj"], spoken: "Sandy called about the menu."), ["target"])
    }

    func testAWindowLeftOutDoesNotHideWhatALaterOneShows() {
        XCTAssertEqual(screenLines(["target", "Kalpetta Cloudnest", "Kalpetta Cloudnest\nENG-2291"], spoken: "Book it under ENG-2291."),
                       ["target", "Kalpetta Cloudnest", "ENG-2291"])
        // Neither does a line of the window dictated into past what it keeps.
        let target = page("target", lines: 150) + "\nKalaivani Sundaresan"
        XCTAssertTrue(screenLines([target, "Team directory\nKalaivani Sundaresan\nFinance"], spoken: "Ask Kalivani to send the invoice.")
            .contains("Kalaivani Sundaresan"))
        // Nor does a line an earlier window looked at drops for its share.
        let vendors = (0..<350).map { "Kalaivani Vendor\($0)" }.joined(separator: "\n")
        XCTAssertTrue(screenLines(["Draft", vendors + "\nThirunavukkarasu Pillai", "Thirunavukkarasu Pillai"],
                                  spoken: "Ask Kalivani and Tirunavukarasu to send it.").contains("Thirunavukkarasu Pillai"))
    }

    func testAWindowInAnotherScriptIsSentWhenItShowsAWordThatWasSaid() {
        XCTAssertEqual(screenLines(["target", "张伟\n李明"], spoken: "请让张伟明天发送发票。"), ["target", "张伟", "李明"])
        XCTAssertEqual(screenLines(["target", "கலைவாணி சுந்தரேசன்"], spoken: "கலைவானி நாளை அனுப்புவார்"), ["target", "கலைவாணி சுந்தரேசன்"])
        XCTAssertEqual(screenLines(["target", "李明"], spoken: "请让张伟明天发送发票。"), ["target"])
        // The prompt sends it too: pairs read Latin letters only.
        XCTAssertTrue(PromptV1.screenContext(["target", "张伟\n李明"], spoken: "请让张伟明天发送发票。")?.contains("张伟") == true)
        XCTAssertTrue(PromptV1.screenContext(["target", "கலைவாணி சுந்தரேசன்"], spoken: "கலைவானி நாளை அனுப்புவார்")?.contains("கலைவாணி") == true)
    }

    func testOneWindowAloneIsCutFromTheTopWhateverWasSaid() {
        let lines = screenLines([page("target", lines: 300)], spoken: "It is target-290.")
        XCTAssertEqual(lines.first, "target-1 is the name on this line of the window")
        XCTAssertFalse(lines.contains { $0.hasPrefix("target-290 ") })
        XCTAssertEqual(lines, screenLines([page("target", lines: 300), "Paper Lanterns"], spoken: "It is target-290."),
                       "and with a window that is left out")
    }

    func testOnlyLookupsStillGoOutAsNamesWhenTheTargetHasNoText() {
        XCTAssertEqual(screenLines(["", "Kalaivani Sundaresan  9:02 AM\nsent the purchase order"], spoken: "Ask Kalivani for it."),
                       ["Kalaivani Sundaresan"])
    }

    func testALineThatWasSaidIsSentFromTheBottomOfALongPage() {
        let long = page("log", lines: 900) + "\nAssignee Thirunavukkarasu Vel\non branch fix/webhook-retry-502"
        let heard = "Tirunavukarasu is the assignee and the branch is fix webhook retry 502"

        XCTAssertTrue(screenLines(["target", long], spoken: heard).contains("Assignee Thirunavukkarasu Vel"))
        XCTAssertTrue(screenLines(["target", long], spoken: heard).contains("fix/webhook-retry-502 (RAW's \"fix webhook retry 502\" is this)"))
        XCTAssertFalse(screenLines(["target", long], spoken: "Please review log 3 today").contains("Assignee Thirunavukkarasu Vel"))
        // A page that fits is sent whole, in its own order.
        XCTAssertEqual(screenLines(["target", "Asha\nBala\nChitra"], spoken: "Ask Chitra or Bala."), ["target", "Asha", "Bala", "Chitra"])
    }

    // MARK: - Pairs instead of the windows looked at

    private let notes = "Trip notes\n[6] book the hotel"
    private var notesAlone: String { PromptV1.screenIntro + "\n<screen>\nTrip notes\n[6] book the hotel\n</screen>\n\n" }

    func testOneWindowAloneIsSentAsItsLines() {
        XCTAssertEqual(PromptV1.screenContext([notes], spoken: "Ask Kalivani about INV 20931."), notesAlone)
    }

    func testASettledDictationGetsASentencePerSpellingAndNoNames() {
        let crm = "Kalaivani Sundaresan  Account owner\nHalvorsen Freight"
        let billing = "INV-20931  Halvorsen Freight  due 4 Dec"
        let spoken = "The invoice is INV 20931 from Halvorsen Freight and Kalivani Sundarason owns the account. Ask her to send it today."

        XCTAssertEqual(PromptV1.screenContext([notes, crm, billing], spoken: spoken), PromptV1.screenIntroWithOthers + """

        RAW's "INV 20931" is INV-20931.
        RAW's "Kalivani Sundarason" is Kalaivani Sundaresan.
        RAW's sentences are all written, also those that tell what another window shows.
        <screen>
        Trip notes
        [6] book the hotel
        </screen>


        """)
    }

    func testWordsEveryDictationHasLeaveItSettled() {
        let ops = "#ops-lagos\nINV-20931 paid"
        let spoken = "Per the sign-on PR, INV 20931 was paid on the 12th of March in Lagos."
        let prompt = PromptV1.screenContext([notes, ops], spoken: spoken) ?? ""

        XCTAssertTrue(prompt.hasPrefix(PromptV1.screenIntroWithOthers + "\nRAW's \"INV 20931\" is INV-20931.\n"), prompt)
        XCTAssertFalse(prompt.contains(PromptV1.screenOthersLabel))
    }

    func testAnUnsettledDictationGetsTheNamesBlock() {
        let crm = "Kalaivani Sundaresan  Account owner\nINV-20931"
        // "Ravati" is on no window, so no pair can say what it is.
        let spoken = "Kalivani Sundarason owns INV 20931. Ask Ravati to send it."

        XCTAssertEqual(PromptV1.screenContext([notes, crm], spoken: spoken), PromptV1.screenNames([notes, crm], spoken: spoken))
        XCTAssertTrue(PromptV1.screenContext([notes, crm], spoken: spoken)?.contains(PromptV1.screenOthersLabel) == true)
    }

    func testANameThatAlsoOpensASentenceIsPaired() {
        let crm = "Kalaivani Sundaresan  Account owner"
        let prompt = PromptV1.screenContext([notes, crm], spoken: "Kalivani will check it. Please ping Kalivani before noon.") ?? ""
        XCTAssertTrue(prompt.contains("RAW's \"Kalivani\" is Kalaivani."), prompt)
    }

    func testAWordWithCapitalsInsideIsSentAsTheWindowWritesIt() {
        let prompt = PromptV1.screenContext([notes, "VoiceiQ release notes\nMcKinsey deck"],
                                            spoken: "Send the Voiceiq notes to the Mckinsey team.") ?? ""
        XCTAssertTrue(prompt.contains("VoiceiQ") && prompt.contains("McKinsey"), prompt)

        // A heading around such a word is no correction of the words around it.
        XCTAssertEqual(PromptV1.screenContext([notes, "VoiceiQ Release Notes"], spoken: "Send the VoiceiQ release notes."), notesAlone)
        let deck = PromptV1.screenContext([notes, "McKinsey Deck"], spoken: "Send the Mckinsey deck today.") ?? ""
        XCTAssertTrue(deck.contains("RAW's \"Mckinsey\" is McKinsey."), deck)
        XCTAssertFalse(deck.contains("McKinsey Deck."), deck)
        // Alone it pairs by its letters, also where it opens a sentence or is written in lowercase.
        for (window, spoken, pair) in [("VoiceiQ", "Voiceiq is ready.", "RAW's \"Voiceiq\" is VoiceiQ."),
                                       ("macOS Settings", "Macos is updated.", "RAW's \"Macos\" is macOS."),
                                       ("GitHub Actions", "The build on github failed.", "RAW's \"github\" is GitHub."),
                                       ("İstanbul office\nVoiceiQ notes", "Send the Voiceiq notes.", "RAW's \"Voiceiq\" is VoiceiQ.")] {
            XCTAssertTrue(PromptV1.screenContext([notes, window], spoken: spoken)?.contains(pair) == true, spoken)
        }
        // A capital that lowercases to more bytes ("İ") elsewhere on screen leaves the check on.
        XCTAssertEqual(SpokenWords("Send the Voiceiq notes.").unsettled(paired: [], shown: "İstanbul office\nVoiceiQ notes"), ["Voiceiq"])
        XCTAssertEqual(SpokenWords("Ping the team in Lagos.").unsettled(paired: [], shown: "İstanbul office\n#ops-lagos"), [])
    }

    func testAWindowThatRepeatsALineIsPairedAsOnce() {
        let row = "Quarterly Review Meeting Notes For The Regional Sales Team And The Customer Success Group In The Northern District Area"
        let spoken = "Send the quarterly notes to the regional team. Ask Kalivani to check them."
        XCTAssertEqual(PromptV1.screenContext([notes, Array(repeating: row, count: 60).joined(separator: "\n") + "\nKalaivani"], spoken: spoken),
                       PromptV1.screenContext([notes, row + "\nKalaivani"], spoken: spoken))
    }

    func testAnOrdinaryWordThatSoundsLikeAWindowsNameGetsNoPair() {
        for (window, spoken) in [
            ("Conformation Report", "Please review the confirmation before sending it."),
            ("Principle Engineering Guide", "The principal reason is cost."),
            ("Principle Engineer", "Ask the principal engineer to sign it."),
            ("Maine Street Bakery", "The shop is on main street now."),
            ("Bored Members Club", "Send it to the board members tonight."),
            // A window that names nothing said pairs nothing, also with a name said near its words.
            ("2 Paper Lanterns  Mira Castellanos  3:47", "Elam Parithi Ganasamurthy from our office will send you the signed copy."),
        ] {
            XCTAssertEqual(PromptV1.screenContext([notes, window], spoken: spoken), notesAlone, spoken)
        }
        // A name heard as ordinary words goes out in the names block, never as a pair.
        let incident = "INC-20931 acknowledged by Saoirse Ní Bhriain"
        let prompt = PromptV1.screenContext([notes, incident], spoken: "INC 20931 was acknowledged by certian ebreen at 2:10.") ?? ""
        XCTAssertTrue(prompt.contains(PromptV1.screenOthersLabel), prompt)
        XCTAssertTrue(prompt.contains("Saoirse Ní Bhriain"))
        XCTAssertFalse(prompt.contains("RAW's \"certian ebreen\" is"))
    }

    func testAWordThatCouldBeTwoSpellingsOrIsShownAsWrittenGetsNoPair() {
        // An identifier read near what was said is sent: paired when it is the only one, else in the names block.
        XCTAssertEqual(PromptV1.screenContext([notes, "RF-60417 open"], spoken: "Close RF0417 today."),
                       PromptV1.screenIntroWithOthers + "\nRAW's \"RF0417\" is RF-60417.\n" + PromptV1.screenAllWritten
                       + notesAlone.dropFirst(PromptV1.screenIntro.count))
        let prompt = PromptV1.screenContext([notes, "RF-60417 open\nRF-70417 closed"], spoken: "Close RF0417 today.") ?? ""
        XCTAssertTrue(prompt.contains(PromptV1.screenOthersLabel) && prompt.contains("RF-60417") && prompt.contains("RF-70417"), prompt)
        XCTAssertFalse(prompt.contains("RAW's \"RF0417\" is"))

        let board = "ZEP-4410 in review\nbranch ZEP4410"
        XCTAssertEqual(PromptV1.screenContext([notes, board], spoken: "Merge ZEP4410 today."), notesAlone)
        XCTAssertTrue(SpokenWords("Merge ZEP4410 today.").pairs(in: " ").isEmpty, "a spelling of no words")
    }
}
