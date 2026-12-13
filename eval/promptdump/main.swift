import Foundation
import VoiceIQBridge

// Prints the dictation prompt the app builds, from the real PromptV1.swift,
// for one eval case read as JSON on stdin:
// {"vocabulary": [...], "spellings": [["wrong","right"]], "customRules": "...", "spelling": "...",
//  "screenText": ["..."], "app": "...", "window": "...", "page": "...",
//  "before": "...", "after": "...", "transcript": "..."}
// With {"output": "..."} instead, it prints the writer's answer after the
// app's own post-processing (the echo guard, given "before" and "transcript",
// and EmailLayout), as CloudTranscriptionService does.
// With {"reply": "..."}, the model's whole reply, it prints a JSON object:
// "text" and "start" as the app reads them (PromptV1.dictationAnswer, then
// the same post-processing and ValidationGate.checkedStart), "inserted" as the insert fits them next to
// "before" and "after" in a field of "kind" (SurroundingText.fitted), and
// "field", the field's text afterwards. With "asHeard": true the reply is
// the tidied transcript, which the app inserts fitted but without the
// writer's post-processing.
// With "pages", "switches" and "keyUp" (eval/dictation/windows.py), the
// screen text is what the app would have read during that dictation: the
// app's own ScreenReads decides which window is read and kept, on a clock
// that puts each window in front when "switches" says. "captures": true
// prints those texts as a JSON array instead of the prompt.
// With {"decision": "..."}, the model's whole reply, it prints keep, retry or tidy.
// With {"accepted": "..."}, the reply asked without the field, it prints "1" when the app
// keeps it (ValidationGate.acceptedWithoutField, after its artifacts are stripped), else "0".
// With {"tidy": "..."}, a transcript, it prints it tidied as the app inserts it
// when no writer answer can go in (Tidy, the default style, and "vocabulary"'s sound-alike spellings).

struct Spec: Decodable {
    var vocabulary: [String]?
    var spellings: [[String]]?
    var customRules: String?
    var spelling: String?
    var screenText: [String]?
    var app: String?
    var window: String?
    var page: String?
    var before: String?
    var after: String?
    var transcript: String?
    var output: String?
    var reply: String?
    var kind: String?
    var pages: [String: Page]?
    var switches: [Switch]?
    var keyUp: Double?
    var readSeconds: Double?
    var captures: Bool?
    var decision: String?
    var accepted: String?
    var tidy: String?
    var asHeard: Bool?

    /// One view of a window: its number and title, as the window server
    /// reports them, and the lines on it.
    struct Page: Decodable {
        var window: UInt32
        var title: String
        var lines: [String]
    }
    struct Switch: Decodable {
        var at: Double
        var page: String
    }
}

/// The screen text of a dictation that had `switches` in front until
/// `keyUp`. Each read takes a screenshot `shot` seconds after it is asked
/// for, which is dropped when another window is in front by then, as the
/// collector drops it, and its text arrives `readSeconds` after it was asked
/// for. The collector looks every `tick` seconds. After key-up nothing new
/// is read; a page still being read is kept when it arrives before the
/// wait the app allows from key-up ends.
func screenText(pages: [String: Spec.Page], switches: [Spec.Switch], keyUp: Double,
                readSeconds: Double) -> [String] {
    let tick = 0.25, shot = 0.15
    let ordered = switches.sorted { $0.at < $1.at }
    func page(at time: Double) -> Spec.Page? {
        ordered.last(where: { $0.at <= time }).flatMap { pages[$0.page] }
    }
    func front(at time: Double) -> FrontWindow? {
        page(at: time).map { FrontWindow(id: $0.window, title: $0.title) }
    }
    var reads = ScreenReads()
    var running: (window: FrontWindow, asked: Double)?
    func finish(upTo time: Double) {
        guard let read = running, read.asked + readSeconds <= time else { return }
        let seen = page(at: read.asked + shot)
        let text = reads.isReading(seen.map { FrontWindow(id: $0.window, title: $0.title) }) ? seen!.lines.joined(separator: "\n") : ""
        reads.finished(read.window, text: text, at: read.asked + readSeconds)
        running = nil
    }
    var time = 0.0
    while time < keyUp {
        finish(upTo: time)
        if let window = reads.tick(front: front(at: time), at: time) { running = (window, time) }
        time += tick
    }
    finish(upTo: keyUp)
    if reads.waitsForRead(at: keyUp) { finish(upTo: keyUp + ScreenReads.lastReadWait) }
    return reads.texts
}

let spec = try JSONDecoder().decode(Spec.self, from: FileHandle.standardInput.readDataToEndOfFile())
// The transcript the app's writer and checks get: a spelling note said
// mid-phrase whose spelling the screen shows is applied (CloudTranscriptionService.write).
var screen = spec.screenText ?? []
if let pages = spec.pages, let switches = spec.switches, let keyUp = spec.keyUp {
    screen = screenText(pages: pages, switches: switches, keyUp: keyUp,
                        readSeconds: spec.readSeconds ?? 0.8)
}
let (transcript, protected) = PromptV1.resolvedSpellings(spec.tidy ?? spec.transcript ?? "", shown: screen)
let rules = (spec.spellings ?? []).compactMap { $0.count == 2 ? ReplacementEngine.Rule(wrong: $0[0], right: $0[1]) : nil }
func decision(_ text: String) -> ValidationGate.WriterDecision {
    ValidationGate.writerDecision(text, before: spec.before ?? "", transcript: transcript,
                                  terms: spec.vocabulary ?? [], protected: protected, rules: rules)
}
func postProcessed(_ output: String, start: LineStart = .sameLine) -> String? {
    let stripped = ValidationGate.stripArtifacts(output)
    guard let guarded = DictionaryTermGuard.apply(stripped, transcript: transcript,
                                                  terms: spec.vocabulary ?? [], protected: protected) else { return nil }
    let unechoed = ValidationGate.droppingEcho(guarded, before: spec.before ?? "",
                                               transcript: transcript, start: start)
    let continued = ValidationGate.continuingSentence(unechoed.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      before: spec.before ?? "")
    let numbered = ValidationGate.restoringListNumber(continued,
                                                      before: spec.before ?? "", transcript: transcript)
    let text = ValidationGate.keepingSpokenLineBreaks(EmailLayout.apply(numbered, customRules: spec.customRules ?? ""),
                                                      transcript: transcript)
    if text != stripped, decision(text) == .tidy { return nil }
    return DictionaryTermGuard.preservesSpellings(protected, in: text, transcript: transcript) ? text : nil
}
func tidied(_ raw: String, protecting phrases: [String]) -> String {
    let spoken = Tidy.spoken(raw, style: .sentences, language: "en")
    let ranges = ReplacementEngine.protectedRanges(phrases, in: spoken)
    let corrected = SoundAlikeSpelling.apply(spec.vocabulary ?? [], to: spoken, language: "en", protected: ranges)
    return Tidy.styled(corrected, style: .sentences, language: "en")
}
if let output = spec.output {
    print(postProcessed(output) ?? tidied(transcript, protecting: protected), terminator: "")
    exit(0)
}
if let reply = spec.decision ?? spec.accepted {
    let parsed = PromptV1.dictationAnswer(fromJSON: reply)
    let answer = parsed?.text ?? reply
    let text = answer.contains(PromptV1.noSpeechToken) ? "" : answer
    if spec.decision != nil {
        let initial = decision(ValidationGate.stripArtifacts(text))
        let rejected = initial == .keep && postProcessed(text, start: parsed?.start ?? .sameLine) == nil
        print(rejected ? .tidy : initial, terminator: "")
    } else {
        let accepted = ValidationGate.acceptedWithoutField(text, before: spec.before ?? "", transcript: transcript,
                                                          terms: spec.vocabulary ?? [], protected: protected, rules: rules)
        print(accepted && postProcessed(text, start: parsed?.start ?? .sameLine) != nil ? "1" : "0", terminator: "")
    }
    exit(0)
}
if spec.tidy != nil {
    print(tidied(transcript, protecting: protected), terminator: "")
    exit(0)
}
if let reply = spec.reply {
    let answer = PromptV1.dictationAnswer(fromJSON: reply)
    let processed = answer.flatMap { spec.asHeard == true ? $0.text : postProcessed($0.text, start: $0.start) }
    let rejected = answer != nil && processed == nil
    let asHeard = spec.asHeard == true || rejected
    let text = processed ?? (rejected ? tidied(transcript, protecting: protected) : "")
    let start = asHeard ? .sameLine : ValidationGate.checkedStart(answer?.start ?? .sameLine, text: text, before: spec.before ?? "",
                                                                  transcript: transcript, customRules: spec.customRules ?? "")
    let around = SurroundingText(before: spec.before ?? "", after: spec.after ?? "",
                                 kind: spec.kind.flatMap(FieldKind.init(rawValue:)))
    let inserted = text.isEmpty ? "" : around.fitted(start.prefix + text)
    let result = ["text": text, "start": start.rawValue, "inserted": inserted,
                  "spellingRejected": rejected ? "yes" : "no", "protected": protected.isEmpty ? "no" : "yes",
                  "field": around.before + inserted + around.after, "parsed": answer == nil ? "no" : "yes"]
    print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self), terminator: "")
    exit(0)
}
if spec.captures == true {
    print(String(decoding: try JSONSerialization.data(withJSONObject: screen), as: UTF8.self), terminator: "")
    exit(0)
}
let surrounding = (spec.before != nil || spec.after != nil)
    ? SurroundingText(before: spec.before ?? "", after: spec.after ?? "") : nil
let place = DictationPlace(appName: spec.app, windowTitle: spec.window, pageURL: spec.page)
let prompt = PromptV1.dictationPrompt(
    vocabulary: spec.vocabulary ?? [],
    spellings: rules.map { (wrong: $0.wrong, right: $0.right) },
    customRules: spec.customRules,
    spelling: spec.spelling,
    screenText: screen,
    surroundingText: surrounding,
    place: place,
    transcript: transcript
)
print(prompt, terminator: "")
