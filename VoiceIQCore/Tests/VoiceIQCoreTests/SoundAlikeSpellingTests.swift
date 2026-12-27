import XCTest
@testable import VoiceIQCore
final class SoundAlikeSpellingTests: XCTestCase {
    private func spell(_ terms: [String], _ text: String, language: String = "en-US") -> String {
        SoundAlikeSpelling.apply(terms, to: text, language: language)
    }

    func testWritesTheListedSpellingOfANameHeardAnotherWay() {
        let names = ["Stacey", "Jon", "Katherine", "Sara", "Kris", "Aimee", "Bryan", "Rachael", "Meghan", "Phillip"]
        XCTAssertEqual(spell(names, "Can you send the invoice to Stacy tomorrow?"), "Can you send the invoice to Stacey tomorrow?")
        XCTAssertEqual(spell(names, "Tonight Stacy and John are coming over."), "Tonight Stacey and Jon are coming over.")
        XCTAssertEqual(spell(names, "We're going to Catherine's party."), "We're going to Katherine's party.")
        XCTAssertEqual(spell(names, "I borrowed Sarah’s car."), "I borrowed Sara’s car.")
        XCTAssertEqual(spell(names, "Then Chris sent over the designs."), "Then Kris sent over the designs.")
        XCTAssertEqual(spell(names, "Thanks, Amy, that helped."), "Thanks, Aimee, that helped.")
        XCTAssertEqual(spell(names, "So Brian booked it with Rachel and Megan."), "So Bryan booked it with Rachael and Meghan.")
        XCTAssertEqual(spell(names, "Late again. Philip is late."), "Late again. Philip is late.", "a sentence opener is left as heard")
    }

    /// Parakeet's spellings of Indian names (Fluid Speech Pro on TTS clips, 2026-11-26).
    func testWritesTheListedSpellingOfAnIndianNameRomanizedAnotherWay() {
        let names = ["Srini", "Meera", "Pooja", "Prashanth", "Bharath", "Kirthi", "Sumanth"]
        XCTAssertEqual(spell(names, "Ask Prashant to check with Sreeni on the release."),
                       "Ask Prashanth to check with Srini on the release.")
        XCTAssertEqual(spell(names, "Ananya and Mira are meeting Puja at 3."), "Ananya and Meera are meeting Pooja at 3.")
        XCTAssertEqual(spell(names, "So Bharat and Kirti are out, ask Sumant."), "So Bharath and Kirthi are out, ask Sumanth.")
        XCTAssertEqual(spell(["Meera", "Sumanth"], "The summit is in the meeting room."), "The summit is in the meeting room.")
        XCTAssertEqual(spell(["Phil", "Seth", "Kip", "Cathy"], "Feel free. Set the date. Keep going, Katie."),
                       "Feel free. Set the date. Keep going, Katie.")
    }

    /// Sounding alike without the same folded spelling counts only inside a sentence, where a
    /// capital means a name, and not right after another capital (a title).
    func testSoundsAlikeOnlyInsideASentence() {
        XCTAssertEqual(spell(["Geoff"], "Let's invite Jeff to the dinner."), "Let's invite Geoff to the dinner.")
        XCTAssertEqual(spell(["Vercel"], "We deploy the site on Versal."), "We deploy the site on Vercel.")
        XCTAssertEqual(spell(["Geoff"], "Jeff fixed the printer."), "Jeff fixed the printer.")
        XCTAssertEqual(spell(["Geoff"], "Done. Jeff fixed it."), "Done. Jeff fixed it.")
        XCTAssertEqual(spell(["Studio"], "We read A Study in Scarlet."), "We read A Study in Scarlet.")
    }

    func testLeavesOtherWordsAlone() {
        XCTAssertEqual(spell(["Marc"], "I mark the spot."), "I mark the spot.", "lowercase words are never names")
        XCTAssertEqual(spell(["Jon"], "Join us. Jen and Jan came."), "Join us. Jen and Jan came.")
        XCTAssertEqual(spell(["Aimee"], "Aim higher. Am I late?"), "Aim higher. Am I late?")
        XCTAssertEqual(spell(["Rune"], "Run the tests."), "Run the tests.")
        XCTAssertEqual(spell(["Sara", "Sarah"], "Sarah and Sara met."), "Sarah and Sara met.", "both are listed")
        XCTAssertEqual(spell(["kubectl", "Al"], "Ask Cubectl and Al."), "Ask Cubectl and Al.", "lowercase and short terms")
        XCTAssertEqual(spell(["Stacey"], "STACY said hi."), "STACY said hi.", "all capitals")
        XCTAssertEqual(spell(["Stacey"], "Stacy hat angerufen.", language: "de-DE"), "Stacy hat angerufen.", "English only")
    }

    func testAWordOfAListedTermStays() {
        XCTAssertEqual(spell(["Stacy Smith", "Stacey"], "Ask Stacy Smith tomorrow."), "Ask Stacy Smith tomorrow.")
    }

    func testQuotesAndBracketsAroundAName() {
        XCTAssertEqual(spell(["Stacey"], "Tell 'Stacy' today."), "Tell 'Stacey' today.")
        XCTAssertEqual(spell(["Vercel"], "Notes. [Versal is next.]"), "Notes. [Versal is next.]")
    }

    func testTwoTermsThatFitEquallyLeaveTheWordAsHeard() {
        XCTAssertEqual(spell(["Stacey", "Stacie"], "Ask Stacy."), "Ask Stacy.")
    }
}
