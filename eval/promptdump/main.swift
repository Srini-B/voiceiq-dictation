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
// With {"decision": "..."}, it prints invalid for a failed request, otherwise keep, retry or tidy.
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
    var outputScript: String?
    var firstReply: String?
    var terms: [String]?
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
let original = spec.tidy ?? spec.transcript ?? ""
let (spelledText, protected) = PromptV1.resolvedSpellings(original, shown: screen)
let dictionary = (spec.spellings ?? []).compactMap { $0.count == 2 ? ReplacementEngine.Rule(wrong: $0[0], right: $0[1]) : nil }
let rules = ReplacementEngine.rules(dictionary, sparing: original)
let script = spec.outputScript.flatMap(OutputScript.init(rawValue:)) ?? .native
let vocabulary = spec.vocabulary ?? []
let terms = spec.terms ?? vocabulary
let resolved = TakebackResolver.resolve(spelledText, terms: terms + protected + rules.map(\.wrong))
let transcript = resolved.text
func process(_ output: String, start: LineStart) -> (decision: ValidationGate.WriterDecision, text: String, start: LineStart) {
    let first = spec.firstReply.flatMap { PromptV1.dictationAnswer(fromJSON: $0) }
    let line = start == .sameLine ? first?.start ?? start : start
    let result = ValidationGate.processedAnswer(output, start: line, before: spec.before ?? "", resolved: resolved,
                                               outputScript: script, terms: terms, vocabulary: vocabulary, protected: protected,
                                               rules: rules, customRules: spec.customRules ?? "")
    if result.decision == .keep, result.text.isEmpty, !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return (.tidy, "", .sameLine)
    }
    return result
}
func tidied(_ raw: String, protecting phrases: [String]) -> String {
    let spoken = Tidy.spoken(raw, style: .sentences, language: "en")
    let replaced = ReplacementEngine.apply(rules, to: spoken, protected: phrases)
    let ranges = ReplacementEngine.protectedRanges(phrases, in: replaced) + PromptV1.spelledWords(replaced).map(\.span)
    let corrected = SoundAlikeSpelling.apply(terms, to: replaced, language: "en", protected: ranges)
    let styled = Tidy.styled(corrected, style: .sentences, language: "en")
    return ValidationGate.droppingRestart(styled, before: spec.before ?? "", transcript: raw) ?? styled
}
if let output = spec.output {
    let result = process(LineStart.dropped(from: output), start: LineStart(of: output))
    print(result.decision == .keep ? result.text : tidied(transcript, protecting: protected), terminator: "")
    exit(0)
}
if spec.tidy != nil {
    print(tidied(transcript, protecting: protected), terminator: "")
    exit(0)
}
if let reply = spec.decision ?? spec.accepted ?? spec.reply {
    let answer = PromptV1.dictationAnswer(fromJSON: reply)
    let blank = answer?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
    let result = spec.asHeard == true || blank ? nil : answer.map { parsed in
        let text = parsed.text.contains(PromptV1.noSpeechToken) ? "" : parsed.text
        return process(text, start: parsed.start)
    }
    let decision = result?.decision ?? .tidy
    if spec.decision != nil {
        print(answer == nil || blank ? "invalid" : String(describing: decision), terminator: "")
        exit(0)
    }
    if spec.accepted != nil {
        print(decision == .keep && result?.text.isEmpty == false ? "1" : "0", terminator: "")
        exit(0)
    }
    let rejected = spec.asHeard != true && decision != .keep
    let text = rejected ? tidied(transcript, protecting: protected) : result?.text ?? answer?.text ?? ""
    let start = rejected ? .sameLine : result?.start ?? .sameLine
    let around = SurroundingText(before: spec.before ?? "", after: spec.after ?? "",
                                 kind: spec.kind.flatMap(FieldKind.init(rawValue:)))
    let inserted = text.isEmpty ? "" : around.fitted(start.prefix + text)
    let report = ["text": text, "start": start.rawValue, "inserted": inserted,
                  "spellingRejected": rejected ? "yes" : "no", "protected": protected.isEmpty ? "no" : "yes",
                  "field": around.before + inserted + around.after, "parsed": answer == nil ? "no" : "yes"]
    print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self), terminator: "")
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
    spellings: dictionary.map { (wrong: $0.wrong, right: $0.right) },
    customRules: spec.customRules,
    spelling: spec.spelling,
    screenText: screen,
    surroundingText: surrounding,
    place: place,
    outputScript: script,
    transcript: transcript
)
print(prompt, terminator: "")
