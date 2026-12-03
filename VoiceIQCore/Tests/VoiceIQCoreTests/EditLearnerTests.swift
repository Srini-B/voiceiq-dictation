#if os(macOS)
import XCTest
@testable import VoiceIQCore

@MainActor
final class EditLearnerTests: XCTestCase {
    private let store = DictionaryStore()

    override func setUp() { Self.clear() }
    override func tearDown() { Self.clear() }

    private nonisolated static func clear() {
        UserDefaults.standard.removeObject(forKey: "dictionaryEntries")
        UserDefaults.standard.removeObject(forKey: "dictionaryTombstones")
    }

    private func fix(_ original: String, _ replacement: String, _ words: Range<Int>) -> LearnedCorrection {
        LearnedCorrection(original: original, replacement: replacement, words: words)
    }

    func testAnAdjacentFixRenamesTheJustLearnedWordIntoAPhrase() {
        let learner = EditLearner(dictionary: store)
        let first = fix("wizpor", "Wyzpr", 2..<3)
        learner.learn([.learn(first)], stillTaught: ["wyzpr": 1])
        let id = store.entries().first?.id
        learner.learn([.revise(replacing: [first], with: fix("wizpor flowqast", "Wyzpr Flowq", 2..<4))], stillTaught: ["wyzpr flowq": 1])
        XCTAssertEqual(store.entries().map(\.term), ["Wyzpr Flowq"])
        XCTAssertEqual(store.entries().first?.id, id)
        XCTAssertEqual(store.entries().first?.learnedFrom, ["wizpor flowqast"])
    }

    /// A just-learned word fixed to the wording it was learned from is not
    /// left heard as itself.
    func testAJustLearnedWordFixedBackIsNotHeardAsItself() {
        let learner = EditLearner(dictionary: store)
        learner.learn([.learn(fix("qrinzo", "Qrinzox", 1..<2))], stillTaught: ["qrinzox": 1])
        learner.learn([.learn(fix("Qrinzox", "Qrinzo", 1..<2))], stillTaught: ["qrinzo": 1])
        XCTAssertEqual(store.entries().map(\.term), ["Qrinzo"])
        XCTAssertEqual(store.entries().first?.learnedFrom, [])
    }

    func testAWordAnotherFixStillTeachesIsKept() {
        let learner = EditLearner(dictionary: store)
        let srini = fix("Qrinnyx", "Qrinzo", 1..<2)
        learner.learn([.learn(srini)], stillTaught: ["qrinzo": 1])
        learner.learn([.learn(fix("Qrinzo", "Qrinza", 4..<5))], stillTaught: ["qrinzo": 1, "qrinza": 1])
        XCTAssertEqual(Set(store.entries().map(\.term)), ["Qrinzo", "Qrinza"])
        learner.learn([.forget(srini)], stillTaught: ["qrinzo": 1, "qrinza": 1])
        XCTAssertEqual(Set(store.entries().map(\.term)), ["Qrinzo", "Qrinza"])
        learner.learn([.forget(srini)], stillTaught: ["qrinza": 1])
        XCTAssertEqual(store.entries().map(\.term), ["Qrinza"])
    }

    func testANameThatIsAlsoAnEnglishWordIsLearnedButAWordFixIsNot() {
        let learner = EditLearner(dictionary: store)
        learner.learn([
            .learn(LearnedCorrection(original: "Sharon", replacement: "Saran", words: 2..<3)),
            .learn(LearnedCorrection(original: "Then", replacement: "Than", words: 5..<6)),
            .learn(LearnedCorrection(original: "Sara", replacement: "Sorry", words: 0..<1, startsSentence: true)),
        ], stillTaught: [:])
        XCTAssertEqual(store.entries().map(\.term), ["Saran"])
    }

    /// The iPhone keyboard's fixes to dictated text (`DictionaryStore.learn`)
    /// follow the rules a new word on the Mac does.
    func testAFixFromTheIPhoneKeyboardIsLearnedByTheMacsRules() {
        XCTAssertTrue(store.learn(LearnedCorrection(original: "Sharon", replacement: "Saran", words: 0..<0)))
        XCTAssertFalse(store.learn(LearnedCorrection(original: "Then", replacement: "Than", words: 0..<0)))
        // The capital only starts the sentence: an ordinary word, not a name.
        XCTAssertFalse(store.learn(LearnedCorrection(original: "Sory", replacement: "Sorry", words: 0..<0, startsSentence: true)))
        // Something was already learned from this wording.
        XCTAssertFalse(store.learn(LearnedCorrection(original: "sharon", replacement: "Shaaron", words: 0..<0)))
        // The same word heard another way is one more pair; the same pair again is not.
        // ("Sarin" would be an ordinary word, which teaches nothing.)
        XCTAssertTrue(store.learn(LearnedCorrection(original: "Sarun", replacement: "Saran", words: 0..<0)))
        XCTAssertFalse(store.learn(LearnedCorrection(original: "sarun", replacement: "Saran", words: 0..<0)))
        XCTAssertEqual(store.entries().map(\.term), ["Saran"])
        XCTAssertEqual(store.entries().first?.source, .auto)
        XCTAssertEqual(store.entries().first?.learnedFrom, ["Sharon", "Sarun"])
        XCTAssertEqual(store.entries().first?.misspellings, [])
    }

    /// Undoing the fix that taught an older word one more heard form leaves
    /// the word: only a word learned moments ago goes with the fix.
    func testUndoingANewHeardFormOfAnOlderWordKeepsTheWord() {
        XCTAssertTrue(store.learn(LearnedCorrection(original: "Sharon", replacement: "Saran", words: 0..<0)))
        var entries = store.entries()
        entries[0].createdAt = Date(timeIntervalSinceNow: -3600)
        store.save(entries)
        let learner = EditLearner(dictionary: store)
        let sarun = fix("Sarun", "Saran", 1..<2)
        learner.learn([.learn(sarun)], stillTaught: ["saran": 1])
        XCTAssertEqual(store.entries().first?.learnedFrom, ["Sharon", "Sarun"])
        learner.learn([.forget(sarun)], stillTaught: [:])
        XCTAssertEqual(store.entries().map(\.term), ["Saran"])
    }

    func testAKeptWordHeardAsItsOwnLowercaseDoesNotBlockTheNewSpelling() {
        let learner = EditLearner(dictionary: store)
        learner.learn([.learn(fix("qrinzo", "Qrinzo", 1..<2))], stillTaught: ["qrinzo": 1])
        learner.learn([.learn(fix("Qrinzo", "Qrinza", 4..<5))], stillTaught: ["qrinzo": 1, "qrinza": 1])
        XCTAssertEqual(Set(store.entries().map(\.term)), ["Qrinzo", "Qrinza"])
    }
}
#endif
