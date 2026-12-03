import Foundation
import VoiceIQBridge

// Prints the dictation prompt the app builds, from the real PromptV1.swift,
// for one eval case read as JSON on stdin:
// {"vocabulary": [...], "spellings": [["wrong","right"]], "customRules": "...", "spelling": "...",
//  "screenText": ["..."], "app": "...", "window": "...", "page": "...",
//  "before": "...", "after": "...", "transcript": "..."}
// With {"output": "..."} instead, it prints the writer's answer after the
// app's own post-processing (the echo guard, given "before" and "transcript",
// and EmailLayout), as AssemblyAITranscriptionService does.
// With {"reply": "..."}, the model's whole reply, it prints a JSON object:
// "text" and "start" as the app reads them (PromptV1.dictationAnswer, then
// the same post-processing and ValidationGate.checkedStart), "inserted" as the insert fits them next to
// "before" and "after" in a field of "kind" (SurroundingText.fitted), and
// "field", the field's text afterwards. With "asHeard": true the reply is
// the tidied transcript, which the app inserts fitted but without the
// writer's post-processing.
// With {"again": "..."}, the model's whole reply, it prints "1" when the app
// would ask again without the field (ValidationGate.writesAgainWithoutField), else "0".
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
    var again: String?
    var tidy: String?
    var asHeard: Bool?
}

let spec = try JSONDecoder().decode(Spec.self, from: FileHandle.standardInput.readDataToEndOfFile())
func postProcessed(_ output: String, start: LineStart = .sameLine) -> String {
    let guarded = DictionaryTermGuard.apply(ValidationGate.stripArtifacts(output), transcript: spec.transcript ?? "",
                                            terms: spec.vocabulary ?? [])
    let unechoed = ValidationGate.droppingEcho(guarded, before: spec.before ?? "",
                                               transcript: spec.transcript ?? "", start: start)
    let continued = ValidationGate.continuingSentence(unechoed.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      before: spec.before ?? "")
    let numbered = ValidationGate.restoringListNumber(continued,
                                                      before: spec.before ?? "", transcript: spec.transcript ?? "")
    return EmailLayout.apply(numbered, customRules: spec.customRules ?? "")
}
if let output = spec.output {
    print(postProcessed(output), terminator: "")
    exit(0)
}
if let again = spec.again {
    let answer = PromptV1.dictationAnswer(fromJSON: again)?.text ?? again
    let text = answer.contains(PromptV1.noSpeechToken) ? "" : answer
    let retry = ValidationGate.writesAgainWithoutField(ValidationGate.stripArtifacts(text), before: spec.before ?? "",
                                                       transcript: spec.transcript ?? "")
    print(retry ? "1" : "0", terminator: "")
    exit(0)
}
if let tidy = spec.tidy {
    let style = TidyStyle.sentences
    // Dictionary names spelled another way take the Dictionary's spelling, as in the app's tidied().
    let corrected = SoundAlikeSpelling.apply(spec.vocabulary ?? [], to: Tidy.spoken(tidy, style: style, language: "en"), language: "en")
    print(Tidy.styled(corrected, style: style, language: "en"), terminator: "")
    exit(0)
}
if let reply = spec.reply {
    let answer = PromptV1.dictationAnswer(fromJSON: reply)
    let asHeard = spec.asHeard == true
    let text = asHeard ? answer?.text ?? "" : answer.map { postProcessed($0.text, start: $0.start) } ?? ""
    let start = asHeard ? .sameLine : ValidationGate.checkedStart(answer?.start ?? .sameLine, text: text, before: spec.before ?? "",
                                                                  transcript: spec.transcript ?? "", customRules: spec.customRules ?? "")
    let around = SurroundingText(before: spec.before ?? "", after: spec.after ?? "",
                                 kind: spec.kind.flatMap(FieldKind.init(rawValue:)))
    let inserted = text.isEmpty ? "" : around.fitted(start.prefix + text)
    let result = ["text": text, "start": start.rawValue, "inserted": inserted,
                  "field": around.before + inserted + around.after, "parsed": answer == nil ? "no" : "yes"]
    print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self), terminator: "")
    exit(0)
}
let surrounding = (spec.before != nil || spec.after != nil)
    ? SurroundingText(before: spec.before ?? "", after: spec.after ?? "") : nil
let place = DictationPlace(appName: spec.app, windowTitle: spec.window, pageURL: spec.page)
let prompt = PromptV1.dictationPrompt(
    vocabulary: spec.vocabulary ?? [],
    spellings: (spec.spellings ?? []).compactMap { $0.count == 2 ? (wrong: $0[0], right: $0[1]) : nil },
    customRules: spec.customRules,
    spelling: spec.spelling,
    screenText: spec.screenText ?? [],
    surroundingText: surrounding,
    place: place,
    transcript: spec.transcript ?? ""
)
print(prompt, terminator: "")
