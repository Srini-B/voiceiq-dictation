import XCTest
@testable import VoiceIQCore

final class ScreenSpeakerNamesTests: XCTestCase {
    /// A snapshot every 3 s for 60 s, each showing the same names.
    private func samples(_ names: [String], single: [String]? = nil, count: Int? = nil) -> [ScreenNameSample] {
        stride(from: 0.0, to: 60, by: 3).map { ScreenNameSample(time: $0, names: names, single: single, count: count) }
    }

    /// The owner talks first, then one far-side speaker for the rest.
    private let twoPeople = [TranscriptSegment(speaker: "you", text: "how is it going", chunkIndex: 0, start: 0, end: 10),
                             TranscriptSegment(speaker: "s1", text: "fine, the build is green", chunkIndex: 0, start: 10, end: 60)]

    func testOneOtherPersonAlwaysOnScreenNamesTheOnlyFarSideSpeaker() {
        let names = ScreenSpeakerNames.match(samples: samples(["Priya Raman", "Google Meet"]), transcript: twoPeople)

        XCTAssertEqual(names?.speakers["s1"]?.name, "Priya Raman")
        XCTAssertNil(names?.probablyMerged)
    }

    func testMorePeopleThanFarSideSpeakersIsMarkedMergedAndNamesNobody() {
        let names = ScreenSpeakerNames.match(samples: samples(["Priya Raman"], count: 3), transcript: twoPeople)

        XCTAssertNil(names?.speakers["s1"])
        XCTAssertEqual(names?.remote, 2)
        XCTAssertEqual(names?.probablyMerged, true)
    }

    func testASingleWordNameSteadyOnScreenIsSeenAndUIWordsAreNot() {
        XCTAssertEqual(ScreenSpeakerNames.singleNames(in: ["Nihal", "Meet", "Chat", "Present now", "nihal_k", "Muhammed Hafeed"]), ["Nihal"])

        let names = ScreenSpeakerNames.match(samples: samples(["Muhammed Hafeed"], single: ["Nihal", "Muhammed"]), transcript: twoPeople)

        XCTAssertTrue(names?.seen.contains("Nihal") == true)
        // A first name standing beside its full name is the same person.
        XCTAssertFalse(names?.seen.contains("Muhammed") == true)
        // Two people on screen, one far-side speaker: neither name is given.
        XCTAssertNil(names?.speakers["s1"])

        // A tag cut short ("May" of "Maya Patel") is not another person, nor is Chrome's own bar;
        // but it could be one ("Dan" beside "Dana Smith"), so the one voice gets neither name.
        let cut = ScreenSpeakerNames.match(samples: samples(["Maya Patel", "Infobar Container"], single: ["May", "Relaunch"]), transcript: twoPeople)
        XCTAssertEqual(cut?.seen, ["Maya Patel"])
        XCTAssertNil(cut?.speakers["s1"])
        let counted = ScreenSpeakerNames.match(samples: samples(["Maya Patel"], single: ["May"], count: 2), transcript: twoPeople)
        XCTAssertEqual(counted?.speakers["s1"]?.name, "Maya Patel")

        // A name that only starts someone else's first name is a person of its own.
        let dan = ScreenSpeakerNames.match(samples: samples(["Daniel Okafor"], single: ["Dan"]), transcript: twoPeople)
        XCTAssertEqual(dan?.seen, ["Dan", "Daniel Okafor"])
    }

    /// A Chrome web app's own window and menu labels are never seen as people.
    func testAWebAppsWindowLabelsAreNotNames() {
        XCTAssertEqual(ScreenSpeakerNames.singleNames(in: ["Uninstall", "Cast", "Print", "Nihal"]), ["Nihal"])

        let names = ScreenSpeakerNames.match(samples: samples(["Maya Patel", "Open in Chrome", "Copy URL", "App info", "Uninstall Google Meet"],
                                                              single: ["Uninstall", "Translate"]), transcript: twoPeople)
        XCTAssertEqual(names?.seen, ["Maya Patel"])
        XCTAssertEqual(names?.speakers["s1"]?.name, "Maya Patel")

        // A Mac window's sidebar heading, on its own line beside a call.
        let sidebar = ScreenSpeakerNames.match(samples: samples(["Maya Patel"], single: ["Conversations"]), transcript: twoPeople)
        XCTAssertEqual(sidebar?.seen, ["Maya Patel"])
    }

    func testTheParticipantCountIsReadFromItsButton() {
        XCTAssertEqual(ScreenSpeakerNames.participantCount(in: ["Participants (3)"]), 3)
        XCTAssertEqual(ScreenSpeakerNames.participantCount(in: ["Show everyone", "People 4"]), 4)
        XCTAssertEqual(ScreenSpeakerNames.participantCount(in: ["5 participants"]), 5)
        XCTAssertNil(ScreenSpeakerNames.participantCount(in: ["Q3 budget", "People"]))
    }

    func testACountReadInOneSnapshotIsAMisread() {
        var all = samples(["Priya Raman"], count: 2)
        all[4].count = 9

        XCTAssertEqual(ScreenSpeakerNames.expectedRemote(samples: all), 1)
    }

    func testSavedScreenNamesWithRetiredExtensionFieldsStillDecode() throws {
        let legacyJSON = """
        {
            "seen": ["Priya Raman"],
            "speakers": {
                "s1": {
                    "name": "Priya Raman",
                    "seen": 12,
                    "of": 15,
                    "talkStart": 1.0,
                    "talkSeconds": 12.0
                }
            }
        }
        """
        let decoded = try JSONDecoder().decode(ScreenNames.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.speakers["s1"], ScreenNames.Match(name: "Priya Raman", seen: 12, of: 15))
    }

    func testTheLastUnnamedVoiceGetsTheLastInviteeOnlyWhenTheInviteAccountsForEveryone() {
        let call = [TranscriptSegment(speaker: "you", text: "let us start", chunkIndex: 0, start: 0, end: 3),
                    TranscriptSegment(speaker: "s1", text: "hi this is Dana from finance with the quote", chunkIndex: 0, start: 3, end: 9),
                    TranscriptSegment(speaker: "s2", text: "our usage went down after we moved the logs to cold storage", chunkIndex: 0, start: 9, end: 15)]
        let invited = ["Dana Whitfield", "Kenji Watanabe"]

        let named = ScreenSpeakerNames.byElimination(nil, transcript: call, named: ["s1": "Dana"], invited: invited)
        XCTAssertEqual(named?.speakers["s2"]?.name, "Kenji Watanabe")
        XCTAssertNotNil(named?.speakers["s2"]?.reason)

        // A third invitee nobody heard: the voice could be either of two people.
        XCTAssertNil(ScreenSpeakerNames.byElimination(nil, transcript: call, named: ["s1": "Dana"],
                                                      invited: invited + ["Lee Park"])?.speakers["s2"])
        // Two voices unnamed: nothing to eliminate.
        XCTAssertNil(ScreenSpeakerNames.byElimination(nil, transcript: call, named: [:], invited: invited)?.speakers["s2"])
        // The last voice said almost nothing: likely echo or a sound, not a person.
        let blip = Array(call.prefix(2)) + [TranscriptSegment(speaker: "s2", text: "mm", chunkIndex: 0, start: 9, end: 10)]
        XCTAssertNil(ScreenSpeakerNames.byElimination(nil, transcript: blip, named: ["s1": "Dana"], invited: invited)?.speakers["s2"])
        // A mic-only recording: no owner track, so the unnamed voice may be the owner.
        let room = Array(call.dropFirst())
        XCTAssertNil(ScreenSpeakerNames.byElimination(nil, transcript: room, named: ["s1": "Dana"], invited: invited)?.speakers["s2"])
    }

    /// s3-four-people's opening: Sara and Rahul answer when addressed. "Thanks
    /// Alex." and "Fair point Grace." address the speaker before, so they name
    /// nobody, and Grace waits for elimination after the notes.
    func testAVoiceAnsweringItsNameIsNamed() {
        let turns: [(String, String)] = [
            ("you", "Morning everyone. Let's go round. Sara, you first."),
            ("s1", "Thanks Alex. Signups were up eight percent last week."),
            ("you", "Nice. Rahul, how did the onboarding email test go?"),
            ("s2", "The shorter email won. Activation went from thirty one to thirty six percent."),
            ("s3", "Before we do, can we check it with the Spanish users first?"),
            ("s2", "Fair point Grace. I can run it on the Spanish segment for one more week."),
        ]
        let call = turns.enumerated().map { index, turn in
            TranscriptSegment(speaker: turn.0, text: turn.1, chunkIndex: 0, start: Double(index * 5), end: Double(index * 5 + 4))
        }
        let invited = ["Sara Lindqvist", "Rahul Mehta", "Grace O'Neill"]
        // The call window shows who is there; only those people can be named.
        let named = ScreenSpeakerNames.byAddress(ScreenNames(seen: invited, speakers: [:]), transcript: call, invited: invited)
        XCTAssertEqual(named?.speakers["s1"]?.name, "Sara Lindqvist")
        XCTAssertEqual(named?.speakers["s2"]?.name, "Rahul Mehta")
        XCTAssertNil(named?.speakers["s3"])

        // An interjection during the address is not the answer.
        let interjected = [TranscriptSegment(speaker: "you", text: "Lots to cover. Sara, can you give the update?", chunkIndex: 0, start: 0, end: 20),
                           TranscriptSegment(speaker: "s2", text: "Sorry, one second.", chunkIndex: 0, start: 2, end: 4),
                           TranscriptSegment(speaker: "s1", text: "Signups were up eight percent.", chunkIndex: 0, start: 21, end: 24)]
        XCTAssertEqual(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Sara Lindqvist", "Rahul Mehta"], speakers: [:]), transcript: interjected,
                                                    invited: ["Sara Lindqvist", "Rahul Mehta"])?.speakers, [:])

        // The user answered "Sara" first, so a voice answering her later is not alone.
        let userFirst = [TranscriptSegment(speaker: "s1", text: "Sara, can you give the update?", chunkIndex: 0, start: 0, end: 4),
                         TranscriptSegment(speaker: "you", text: "Signups were up eight percent.", chunkIndex: 0, start: 5, end: 9),
                         TranscriptSegment(speaker: "s1", text: "Sara, and the email test?", chunkIndex: 0, start: 10, end: 14),
                         TranscriptSegment(speaker: "s2", text: "The shorter email won.", chunkIndex: 0, start: 15, end: 19)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Sara Lindqvist"], speakers: [:]), transcript: userFirst,
                                                  invited: ["Sara Lindqvist"])?.speakers["s2"])
        // Answering alone, the user earns no name (Neon on #275).
        XCTAssertNil(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Sara Lindqvist"], speakers: [:]), transcript: Array(userFirst.prefix(2)),
                                                  invited: ["Sara Lindqvist"])?.speakers["you"])

        // Addressed by first name only, against a two-word invitee; a name on
        // screen already given to another voice is not given again.
        let muhammed = ScreenNames(seen: ["Muhammed Hafeed"], speakers: [:]), sara = ScreenNames(seen: ["Sara Lindqvist"], speakers: [:])
        let short = [TranscriptSegment(speaker: "you", text: "Muhammed, where are we with the screenshots?", chunkIndex: 0, start: 0, end: 3),
                     TranscriptSegment(speaker: "s1", text: "I have four of the six done.", chunkIndex: 0, start: 3, end: 6)]
        XCTAssertEqual(ScreenSpeakerNames.byAddress(muhammed, transcript: short, invited: ["Muhammed Hafeed"])?.speakers["s1"]?.name,
                       "Muhammed Hafeed")
        // Transcription's spelling of the name counts; a different name does not.
        let spelt = [TranscriptSegment(speaker: "you", text: "Muhammad, where are we?", chunkIndex: 0, start: 0, end: 3),
                     TranscriptSegment(speaker: "s1", text: "I have four of the six done.", chunkIndex: 0, start: 3, end: 6)]
        XCTAssertEqual(ScreenSpeakerNames.byAddress(muhammed, transcript: spelt, invited: ["Muhammed Hafeed"])?.speakers["s1"]?.name,
                       "Muhammed Hafeed")
        // Spelt the transcription's way in the answer too: still about Sara, so nobody's.
        let sarah = [TranscriptSegment(speaker: "you", text: "Sarah, can you give the update?", chunkIndex: 0, start: 0, end: 2),
                     TranscriptSegment(speaker: "s1", text: "Sarah is out today, I can cover.", chunkIndex: 0, start: 2, end: 5)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: sarah, invited: ["Sara Lindqvist"])?.speakers["s1"])
        // A reply that says the name, "I'm Sarah" included, is left to the notes, which read introductions.
        let hiSarah = [sarah[0], TranscriptSegment(speaker: "s1", text: "Hi, I'm Sarah. Signups were up.", chunkIndex: 0, start: 2, end: 5)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: hiSarah, invited: ["Sara Lindqvist"])?.speakers["s1"])
        // Words that sound like a surname are not addresses (Codex on #129).
        XCTAssertNil(ScreenSpeakerNames.addressed(in: "Right, let us move on.", among: ["Chris Wright"]))
        XCTAssertNil(ScreenSpeakerNames.addressed(in: "Thanks, that helps.", among: ["Tom Hanks"]))
        // Sentence openers are not names on screen or invitees (Neon on #129).
        XCTAssertNil(ScreenSpeakerNames.addressed(in: "Next, let's check the budget.", among: ["Next Steps"]))
        XCTAssertNil(ScreenSpeakerNames.addressed(in: "Well, you first.", among: ["Tom Wells"]))
        let mary = [TranscriptSegment(speaker: "you", text: "Mary, where are we?", chunkIndex: 0, start: 0, end: 3), spelt[1]]
        XCTAssertNil(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Mark Stone"], speakers: [:]), transcript: mary, invited: ["Mark Stone"])?.speakers["s1"])
        // A gallery showing the invitees too is still one person per name.
        let gallery = ScreenNames(seen: ["Muhammed Hafeed", "Nihal", "Google Meet"], speakers: [:])
        XCTAssertEqual(ScreenSpeakerNames.byAddress(gallery, transcript: short, invited: ["Nihal", "Muhammed Hafeed"])?.speakers["s1"]?.name,
                       "Muhammed Hafeed")
        // A voice that may be two people is named by nobody's answer.
        let merged = ScreenNames(seen: ["Muhammed Hafeed"], speakers: [:], probablyMerged: true)
        XCTAssertNil(ScreenSpeakerNames.byAddress(merged, transcript: short, invited: ["Muhammed Hafeed"])?.speakers["s1"])
        let screen = ScreenNames(seen: ["Muhammed Hafeed"], speakers: ["s2": .init(name: "Muhammed Hafeed", seen: 9, of: 10)])
        XCTAssertNil(ScreenSpeakerNames.byAddress(screen, transcript: short, invited: ["Muhammed Hafeed"])?.speakers["s1"])

        // One voice answering two names keeps neither.
        let both = short + [TranscriptSegment(speaker: "you", text: "Nihal, anything else?", chunkIndex: 0, start: 6, end: 8),
                            TranscriptSegment(speaker: "s1", text: "No, that is all from me.", chunkIndex: 0, start: 8, end: 10)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(gallery, transcript: both, invited: ["Nihal", "Muhammed Hafeed", "Lee Park"])?.speakers["s1"])
        // A name another voice also answered is nobody's, even when the first
        // voice answered two names (Codex on #129).
        let crossed = both + [TranscriptSegment(speaker: "you", text: "Nihal, and you?", chunkIndex: 0, start: 10, end: 12),
                              TranscriptSegment(speaker: "s2", text: "Fine here.", chunkIndex: 0, start: 12, end: 14)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(gallery, transcript: crossed, invited: ["Nihal", "Muhammed Hafeed", "Lee Park"])?.speakers["s2"])
        // A turn addressing two people hands over to neither.
        let handover = [TranscriptSegment(speaker: "you", text: "Sara, thanks for yesterday. Rahul, can you give the update?", chunkIndex: 0, start: 0, end: 4),
                        TranscriptSegment(speaker: "s1", text: "The shorter email won.", chunkIndex: 0, start: 4, end: 6)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Sara Lindqvist", "Rahul Mehta"], speakers: [:]), transcript: handover,
                                                  invited: ["Sara Lindqvist", "Rahul Mehta", "Lee Park"])?.speakers["s1"])
        // Two Saras invited and one already on screen: "Sara," is still ambiguous.
        let saras = ScreenNames(seen: ["Sara Jones", "Sara Smith"], speakers: ["s2": .init(name: "Sara Jones", seen: 9, of: 10)])
        let ask = [TranscriptSegment(speaker: "you", text: "Sara, status?", chunkIndex: 0, start: 0, end: 2),
                   TranscriptSegment(speaker: "s1", text: "All green.", chunkIndex: 0, start: 2, end: 4)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(saras, transcript: ask, invited: ["Sara Jones", "Sara Smith", "Lee Park"])?.speakers["s1"])
        // Someone covering for the person addressed is not named after them.
        let covering = [TranscriptSegment(speaker: "you", text: "Sara, can you give the update?", chunkIndex: 0, start: 0, end: 2),
                        TranscriptSegment(speaker: "s1", text: "I'm Rahul, covering the update today.", chunkIndex: 0, start: 2, end: 5)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: covering, invited: ["Sara Lindqvist"])?.speakers["s1"])
        let curly = [covering[0], TranscriptSegment(speaker: "s1", text: "I’m Rahul, covering the update today.", chunkIndex: 0, start: 2, end: 5)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: curly, invited: ["Sara Lindqvist"])?.speakers["s1"])
        let mentioned = [covering[0], TranscriptSegment(speaker: "s1", text: "Sara is out, I can cover.", chunkIndex: 0, start: 2, end: 5)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: mentioned, invited: ["Sara Lindqvist"])?.speakers["s1"])
        // The addresser going on before anyone answers leaves the address unanswered.
        let movedOn = [covering[0], TranscriptSegment(speaker: "you", text: "Never mind, let us move on to the budget.", chunkIndex: 0, start: 2, end: 5),
                       TranscriptSegment(speaker: "s1", text: "The budget is on track.", chunkIndex: 0, start: 5, end: 7)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(sara, transcript: movedOn, invited: ["Sara Lindqvist"])?.speakers["s1"])
        // "Sara" and "Sara Smith" invited, in either order, are two people.
        let twoSaras = ScreenNames(seen: ["Sara", "Sara Smith"], speakers: [:])
        XCTAssertNil(ScreenSpeakerNames.byAddress(twoSaras, transcript: ask, invited: ["Sara", "Sara Smith"])?.speakers["s1"])
        XCTAssertNil(ScreenSpeakerNames.byAddress(twoSaras, transcript: ask, invited: ["Sara Smith", "Sara"])?.speakers["s1"])
    }

    /// An invitee who did not come can still be addressed, and whoever answers
    /// is then someone else: Grace answering "Rahul," while Rahul is away
    /// (s3-four-people with Rahul absent). An invitee's name counts only when
    /// the call window shows it, and never for an answer about someone else.
    func testAThirdPersonAnsweringAnAbsentInviteeIsNotNamed() {
        let absent = [TranscriptSegment(speaker: "you", text: "Rahul, how did the onboarding email test go?", chunkIndex: 0, start: 0, end: 3),
                      TranscriptSegment(speaker: "s1", text: "Before we do, can we check it with the Spanish users first?", chunkIndex: 0, start: 3, end: 6)]
        let invited = ["Sara Lindqvist", "Rahul Mehta", "Grace O'Neill"]
        XCTAssertNil(ScreenSpeakerNames.byAddress(nil, transcript: absent, invited: invited))
        // Two of three came; the absent one's name goes to neither.
        let two = absent + [TranscriptSegment(speaker: "s2", text: "Signups were up eight percent.", chunkIndex: 0, start: 6, end: 9)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(nil, transcript: two, invited: invited))
        // A window showing Grace and Sara, not Rahul, does not vouch for him.
        let window = ScreenNames(seen: ["Grace O'Neill", "Sara Lindqvist"], speakers: [:])
        XCTAssertNil(ScreenSpeakerNames.byAddress(window, transcript: two, invited: invited)?.speakers["s1"])
        // Shown on screen, he is there, and the voice answering is his.
        let shown = ScreenNames(seen: ["Rahul Mehta", "Sara Lindqvist"], speakers: [:])
        XCTAssertEqual(ScreenSpeakerNames.byAddress(shown, transcript: two, invited: invited)?.speakers["s1"]?.name, "Rahul Mehta")
        // As many voices as invitees, but one may be a guest in Rahul's place:
        // without the window, nobody (CodeRabbit on #255).
        let all = two + [TranscriptSegment(speaker: "s3", text: "Fair point.", chunkIndex: 0, start: 9, end: 11)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(nil, transcript: all, invited: invited))
        // Shown on screen, but the answer is about someone else.
        for reply in ["He is on mute, he says the short one won.", "She has the numbers, give her a second.", "He's on mute.",
                      "She’s on mute.", "The numbers are hers."] {
            let about = [absent[0], TranscriptSegment(speaker: "s1", text: reply, chunkIndex: 0, start: 3, end: 6)]
            XCTAssertNil(ScreenSpeakerNames.byAddress(shown, transcript: about, invited: invited)?.speakers["s1"], reply)
        }
        let pair = ScreenNames(seen: ["Sara Lindqvist", "Rahul Mehta"], speakers: [:])
        // A reply set aside for its pronoun still shows the voice answering a
        // second name, so the first is not left standing (Codex on #255).
        let twoNames = [TranscriptSegment(speaker: "you", text: "Sara, can you give the update?", chunkIndex: 0, start: 0, end: 2),
                        TranscriptSegment(speaker: "s1", text: "I can cover the update today.", chunkIndex: 0, start: 2, end: 4),
                        TranscriptSegment(speaker: "you", text: "Rahul, how did the review go?", chunkIndex: 0, start: 4, end: 6),
                        TranscriptSegment(speaker: "s1", text: "I sent him the report yesterday.", chunkIndex: 0, start: 6, end: 8)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(pair, transcript: twoNames, invited: ["Sara Lindqvist", "Rahul Mehta"])?.speakers["s1"])
        // A name another voice answered is nobody's, even when that answer was set aside.
        let both = [TranscriptSegment(speaker: "you", text: "Rahul, how did the review go?", chunkIndex: 0, start: 0, end: 2),
                    TranscriptSegment(speaker: "s1", text: "I sent him the report.", chunkIndex: 0, start: 2, end: 4),
                    TranscriptSegment(speaker: "you", text: "Rahul, and the numbers?", chunkIndex: 0, start: 4, end: 6),
                    TranscriptSegment(speaker: "s2", text: "They are up eight percent.", chunkIndex: 0, start: 6, end: 8)]
        XCTAssertNil(ScreenSpeakerNames.byAddress(pair, transcript: both, invited: ["Sara Lindqvist", "Rahul Mehta"])?.speakers["s2"])
        // A voice the window already named answering "Rahul," makes him nobody's (CodeRabbit on #255).
        let grace = ScreenNames(seen: ["Rahul Mehta", "Grace O'Neill"], speakers: ["s1": .init(name: "Grace O'Neill", seen: 9, of: 10)])
        let graceFirst = [TranscriptSegment(speaker: "you", text: "Rahul, status?", chunkIndex: 0, start: 0, end: 2),
                          TranscriptSegment(speaker: "s1", text: "All green on my side.", chunkIndex: 0, start: 2, end: 4),
                          TranscriptSegment(speaker: "you", text: "Rahul, and the numbers?", chunkIndex: 0, start: 4, end: 6),
                          TranscriptSegment(speaker: "s2", text: "They are up eight percent.", chunkIndex: 0, start: 6, end: 8)]
        let byGrace = ScreenSpeakerNames.byAddress(grace, transcript: graceFirst, invited: ["Rahul Mehta", "Grace O'Neill"])
        XCTAssertNil(byGrace?.speakers["s2"])
        XCTAssertEqual(byGrace?.speakers["s1"]?.name, "Grace O'Neill")
        // Someone cutting in after an address to a person already named keeps their own name.
        let named = ScreenNames(seen: ["Sara Lindqvist", "Rahul Mehta"], speakers: ["s2": .init(name: "Sara Lindqvist", seen: 9, of: 10)])
        let cutIn = [TranscriptSegment(speaker: "you", text: "Rahul, how did the review go?", chunkIndex: 0, start: 0, end: 2),
                     TranscriptSegment(speaker: "s1", text: "The shorter email won.", chunkIndex: 0, start: 2, end: 4),
                     TranscriptSegment(speaker: "you", text: "Sara, did you send the deck?", chunkIndex: 0, start: 4, end: 6),
                     TranscriptSegment(speaker: "s1", text: "Not yet, I can check.", chunkIndex: 0, start: 6, end: 8),
                     TranscriptSegment(speaker: "s2", text: "Sent it this morning.", chunkIndex: 0, start: 8, end: 10)]
        XCTAssertEqual(ScreenSpeakerNames.byAddress(named, transcript: cutIn, invited: ["Sara Lindqvist", "Rahul Mehta"])?.speakers["s1"]?.name,
                       "Rahul Mehta")
        // A one-word tile vouches only for the person it can only be.
        let saras = [TranscriptSegment(speaker: "you", text: "Sara Smith, status?", chunkIndex: 0, start: 0, end: 2),
                     TranscriptSegment(speaker: "s1", text: "All green.", chunkIndex: 0, start: 2, end: 4)]
        let tile = ScreenNames(seen: ["Sara"], speakers: [:])
        XCTAssertNil(ScreenSpeakerNames.byAddress(tile, transcript: saras, invited: ["Sara Jones", "Sara Smith"])?.speakers["s1"])
        // With one Sara invited, it vouches for her; a full-name tile vouches
        // for its person even beside a "Sara" invitee.
        XCTAssertEqual(ScreenSpeakerNames.byAddress(tile, transcript: saras, invited: ["Sara Smith"])?.speakers["s1"]?.name, "Sara Smith")
        XCTAssertEqual(ScreenSpeakerNames.byAddress(ScreenNames(seen: ["Sara Smith"], speakers: [:]), transcript: saras,
                                                    invited: ["Sara", "Sara Smith"])?.speakers["s1"]?.name, "Sara Smith")
    }

    /// The meetings eval scripts, read with their true speakers and a call
    /// window showing the people there: no voice gets another person's name,
    /// with or without the calendar, in the whole meeting or with the owner
    /// and any one other person alone, where addresses to the people left out
    /// go unanswered or meet someone else. Without a window nobody is named.
    func testTheEvalMeetingsNameNoVoiceWrongly() throws {
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../eval/meetings/scripts").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: scripts, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        XCTAssertEqual(files.count, 4)
        // The whole meetings keep the names their addresses give.
        let kept = ["s2-three-people.json": ["Nihal", "Muhammed Hafeed"], "s3-four-people.json": ["Sara Lindqvist", "Rahul Mehta"],
                    "s4-names-unsaid.json": ["Dana Whitfield"]]
        for file in files {
            let script = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let owner = try XCTUnwrap(script["owner"] as? String)
            let turns = try XCTUnwrap(script["turns"] as? [[String]])
            let calendar = try XCTUnwrap(script["calendar"] as? [String])
            var ids = [owner: MeetingSpeaker.you]
            for turn in turns where ids[turn[0]] == nil { ids[turn[0]] = "s\(ids.count)" }
            let person = Dictionary(uniqueKeysWithValues: ids.map { ($0.value, $0.key) })
            let meeting = turns.enumerated().map { index, turn in
                TranscriptSegment(speaker: ids[turn[0]]!, text: turn[1], chunkIndex: 0, start: Double(index * 6), end: Double(index * 6 + 5))
            }
            func window(_ transcript: [TranscriptSegment]) -> ScreenNames {
                ScreenNames(seen: MeetingSpeaker.others(in: transcript).map { person[$0]! }, speakers: [:])
            }
            let whole = ScreenSpeakerNames.byAddress(window(meeting), transcript: meeting, invited: calendar)?.speakers.values.map(\.name) ?? []
            XCTAssertEqual(Set(whole), Set(kept[file.lastPathComponent] ?? []), file.lastPathComponent)
            let pairs = person.keys.filter { $0 != MeetingSpeaker.you }.map { far in meeting.filter { [MeetingSpeaker.you, far].contains($0.speaker) } }
            for transcript in [meeting] + pairs {
                for invited in [calendar, []] {
                    XCTAssertNil(ScreenSpeakerNames.byAddress(nil, transcript: transcript, invited: invited), file.lastPathComponent)
                    for (speaker, match) in ScreenSpeakerNames.byAddress(window(transcript), transcript: transcript, invited: invited)?.speakers ?? [:] {
                        XCTAssertTrue(ScreenSpeakerNames.sameName(match.name, person[speaker]!),
                                      "\(file.lastPathComponent): \(person[speaker]!) named \(match.name)")
                    }
                }
            }
        }
    }

    /// A gallery shows everyone all the time, so names on screen say nothing
    /// about who talked; the page's own speaking marks do. Each voice gets the
    /// name marked while only it talked, and a voice never marked gets none.
    func testSpeakingMarksNameEachVoiceInAGalleryAndNoMarkNamesNobody() {
        let gallery = ["Maya Patel", "Daniel Okafor", "Lena Fischer"]
        let call = [TranscriptSegment(speaker: "you", text: "welcome all", chunkIndex: 0, start: 0, end: 5),
                    TranscriptSegment(speaker: "s1", text: "thanks, the launch moved", chunkIndex: 0, start: 5, end: 25),
                    TranscriptSegment(speaker: "s2", text: "the budget is fine", chunkIndex: 0, start: 25, end: 45),
                    TranscriptSegment(speaker: "s1", text: "then we ship friday", chunkIndex: 0, start: 45, end: 60),
                    // Lena's mic is off on the call; this voice is someone else in her room.
                    TranscriptSegment(speaker: "s3", text: "sorry, wrong room", chunkIndex: 0, start: 60, end: 70)]
        let marks = { (time: Double) -> [String] in
            switch time {
            case 5..<25, 45..<60: ["Maya Patel"]
            case 25..<45: ["Daniel Okafor"]
            default: []
            }
        }
        let samples = stride(from: 0.0, to: 70, by: 1).map { ScreenNameSample(time: $0, names: gallery, speaking: marks($0)) }

        let names = ScreenSpeakerNames.match(samples: samples, transcript: call)

        XCTAssertEqual(names?.speakers["s1"]?.name, "Maya Patel")
        XCTAssertEqual(names?.speakers["s2"]?.name, "Daniel Okafor")
        XCTAssertNil(names?.speakers["s3"])
        // Without the marks the same gallery names nobody.
        let unmarked = ScreenSpeakerNames.match(samples: samples.map { ScreenNameSample(time: $0.time, names: $0.names) }, transcript: call)
        XCTAssertNil(unmarked?.speakers["s1"])
        XCTAssertNil(unmarked?.speakers["s2"])

        // One far-side voice, and a tile marked through the user's turns
        // too (an animation, echo): that is no one's mark. Marked only while
        // the voice talks, it is (Neon on #239).
        let pair = [TranscriptSegment(speaker: "you", text: "welcome", chunkIndex: 0, start: 0, end: 10),
                    TranscriptSegment(speaker: "s1", text: "thanks", chunkIndex: 0, start: 10, end: 40),
                    TranscriptSegment(speaker: "you", text: "great", chunkIndex: 0, start: 40, end: 50)]
        let always = stride(from: 0.5, to: 50, by: 1).map { (time: Double) in ScreenNameSample(time: time, names: gallery, speaking: ["Lena Fischer"]) }
        XCTAssertEqual(ScreenSpeakerNames.match(samples: always, transcript: pair)?.speakers ?? [:], [:])
        let talking = stride(from: 0.5, to: 50, by: 1).map { (time: Double) in
            ScreenNameSample(time: time, names: gallery, speaking: (10..<40).contains(time) ? ["Lena Fischer"] : [])
        }
        XCTAssertEqual(ScreenSpeakerNames.match(samples: talking, transcript: pair)?.speakers["s1"]?.name, "Lena Fischer")
    }

    /// Marks follow the voice with no delay: in quick turns a lag would put
    /// each mark in the previous speaker's turn. A voice that talks most of
    /// the call is still named, and snapshots without marks do not count.
    func testSpeakingMarksNameQuickTurnsAndTheMostTalkativeVoice() {
        // Turns of 1 s, s1 and s2 by turns; s1 also talks alone from 40 to
        // 100 s. With any lag from 0.5 s on, every quick-turn mark lands in
        // the other voice's turn.
        var call: [TranscriptSegment] = []
        for index in 0..<40 {
            let start = Double(index)
            call.append(TranscriptSegment(speaker: index % 2 == 0 ? "s1" : "s2", text: "turn", chunkIndex: 0, start: start, end: start + 1))
        }
        call.append(TranscriptSegment(speaker: "s1", text: "long", chunkIndex: 0, start: 40, end: 100))
        func mark(_ time: Double) -> [String] { time >= 40 || Int(time) % 2 == 0 ? ["Maya Patel"] : ["Daniel Okafor"] }
        var ticks: [ScreenNameSample] = stride(from: 0.25, to: 100, by: 0.5).map { (time: Double) in
            ScreenNameSample(time: time, names: ["Maya Patel", "Daniel Okafor"], speaking: mark(time))
        }
        // A snapshot that shows only Daniel's tile while Maya talks is no mark.
        ticks += stride(from: 41.0, to: 100, by: 3).map { (time: Double) in ScreenNameSample(time: time, names: ["Daniel Okafor"]) }
        ticks.sort { $0.time < $1.time }

        let names = ScreenSpeakerNames.match(samples: ticks, transcript: call)

        XCTAssertEqual(names?.speakers["s1"]?.name, "Maya Patel")
        XCTAssertEqual(names?.speakers["s2"]?.name, "Daniel Okafor")
        // Fewer than ten marked samples are no evidence on their own: the
        // eight below would name both voices, but as snapshots they show
        // both names all the time.
        let few = ticks.filter { $0.speaking != nil && $0.time < 4 }
        XCTAssertEqual(ScreenSpeakerNames.match(samples: few, transcript: call)?.speakers ?? [:], [:])
        // Maya's tile tag cut to "May" is no one's name, marked or not.
        let cut = ticks.map { sample in
            var out = sample
            out.single = ["May"]
            out.speaking = sample.speaking?.map { (name: String) -> String in name == "Maya Patel" ? "May" : name }
            return out
        }
        let cutNames = ScreenSpeakerNames.match(samples: cut, transcript: call)
        XCTAssertNil(cutNames?.speakers["s1"])
        XCTAssertEqual(cutNames?.speakers["s2"]?.name, "Daniel Okafor")
        // Marks only in the first 20 s (the hold ended): Daniel, who talks
        // only after, is named from the active-speaker snapshots.
        let early = [TranscriptSegment(speaker: "s1", text: "a", chunkIndex: 0, start: 0, end: 20),
                     TranscriptSegment(speaker: "s2", text: "b", chunkIndex: 0, start: 20, end: 60),
                     TranscriptSegment(speaker: "s1", text: "c", chunkIndex: 0, start: 60, end: 100)]
        var ended: [ScreenNameSample] = stride(from: 0.25, to: 20, by: 0.5).map { (time: Double) in
            ScreenNameSample(time: time, names: ["Maya Patel", "Daniel Okafor"], speaking: ["Maya Patel"])
        }
        for time in stride(from: 25.0, to: 100, by: 3) {
            ended.append(ScreenNameSample(time: time, names: [time < 60 ? "Daniel Okafor" : "Maya Patel"]))
        }
        let endedNames = ScreenSpeakerNames.match(samples: ended, transcript: early)
        XCTAssertEqual(endedNames?.speakers["s1"]?.name, "Maya Patel")
        XCTAssertEqual(endedNames?.speakers["s2"]?.name, "Daniel Okafor")
        // Snapshots spelling Maya another way more often fold her marks with her name.
        var misread = ticks
        for time in stride(from: 0.1, to: 100, by: 0.4) { misread.append(ScreenNameSample(time: time, names: ["Maya Pate1"])) }
        XCTAssertEqual(ScreenSpeakerNames.match(samples: misread, transcript: call)?.speakers["s1"]?.name, "Maya Pate1")
    }

    /// A Meet-like page: a grid of two tiles, each a name and an equalizer,
    /// and a participants list naming both. Each name's tile is its whole
    /// grid cell, not the list row; the grid holding both is no tile.
    func testTilesAreTheLargestOneNameSubtreeAndSpeakingNeedsRepeatedChanges() {
        typealias N = SpeakingTiles.Node
        let nodes = [N(parent: nil, text: ""),
                     N(parent: 0, text: ""),
                     N(parent: 1, text: ""), N(parent: 2, text: "Maya Patel"), N(parent: 2, text: ""),
                     N(parent: 1, text: ""), N(parent: 5, text: "Daniel Okafor"), N(parent: 5, text: ""),
                     N(parent: 0, text: ""),
                     N(parent: 8, text: "Maya Patel"), N(parent: 8, text: "Daniel Okafor")]
        let tiles = SpeakingTiles.tiles(nodes) { $0.contains(" ") }

        XCTAssertEqual(tiles["Maya Patel"], .init(tag: 3, members: [2, 4, 3]))
        XCTAssertEqual(tiles["Daniel Okafor"].map { Set($0.members) }, [5, 6, 7])
        // With one name on the page, the page is no tile.
        XCTAssertEqual(SpeakingTiles.tiles(Array(nodes.prefix(5))) { $0.contains(" ") }, [:])

        // Maya's equalizer changes on every read; Daniel's tile changes twice
        // (a hover in and out); Lena's three times.
        let looks = [("a", "x", "1"), ("b", "y", "2"), ("a", "y", "1"), ("c", "x", "1"), ("b", "x", "2"), ("a", "x", "2")]
        let reads = looks.map { ["Maya Patel": $0.0, "Daniel Okafor": $0.1, "Lena Fischer": $0.2] }
        XCTAssertEqual(SpeakingTiles.speaking(reads), ["Lena Fischer", "Maya Patel"])
        // A tile missing from a read has no change counted there.
        var gaps = reads
        for index in [1, 3] { gaps[index]["Lena Fischer"] = nil }
        XCTAssertEqual(SpeakingTiles.speaking(gaps), ["Maya Patel"])
    }

    /// Tiles come only from the page (`root`), the user's own tile bounds the tile beside it,
    /// and one recognized tile is no reading (Neon on 0.11.0).
    func testTilesStayInsideThePageAndTheOwnersTileIsABoundary() {
        typealias N = SpeakingTiles.Node
        // 0 window, 1 toolbar with 6 controls, 8 page, 9 grid; row 10 holds Maya's and the user's
        // cells; 15 is Daniel's cell.
        var nodes = [N(parent: nil, text: ""), N(parent: 0, text: "")]
        nodes += (0..<6).map { _ in N(parent: 1, text: "") }
        nodes += [N(parent: 0, text: ""), N(parent: 8, text: ""),
                  N(parent: 9, text: ""),
                  N(parent: 10, text: ""), N(parent: 11, text: "Maya Patel"),
                  N(parent: 10, text: ""), N(parent: 13, text: "Priya (You)"),
                  N(parent: 9, text: ""), N(parent: 15, text: "Daniel Okafor"), N(parent: 15, text: "")]
        let isName = { (text: String) in text.contains(" ") && !text.contains("(You)") }
        let isOwner = { (text: String) in text.contains("(You)") }
        let tiles = SpeakingTiles.tiles(nodes, root: 8, isName: isName, isOwner: isOwner)

        // Maya's tile is her cell, not the row that also holds the user's tile.
        XCTAssertEqual(tiles["Maya Patel"].map { Set($0.members) }, [11, 12])
        XCTAssertEqual(tiles["Daniel Okafor"].map { Set($0.members) }, [15, 16, 17])
        XCTAssertNil(tiles["Priya (You)"])
        // Without the owner as a boundary, Maya's tile took in the user's.
        XCTAssertEqual(SpeakingTiles.tiles(nodes, root: 8, isName: isName)["Maya Patel"].map { Set($0.members) }, [10, 11, 12, 13, 14])

        // With Daniel's name unrecognized ("Guest"), Maya's is the only recognized tile: no reading.
        var guest = nodes
        guest[16].text = "Guest"
        XCTAssertEqual(SpeakingTiles.tiles(guest, root: 8, isName: isName, isOwner: isOwner), [:])
    }
}

