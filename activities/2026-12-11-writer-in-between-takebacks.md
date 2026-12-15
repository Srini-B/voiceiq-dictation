# Writer: light edits, and take-backs that stick (2026-12-11)

cyron asked for two writer changes. First, cleanup "in between" strict clean verbatim (#298) and full polish: light grammar fixes and tightening, but never meaning he didn't say. Second, his report from 11 Dec: when he corrects himself ("not this, that", "I mean …") on Cohere Transcribe 2, the inserted text keeps both versions, "exactly what I said, with the change of mind as well".

## Why take-backs came out as said

Two causes, both measured on real transcripts (below).

1. **The field check threw the writer's correct answer away.** When the field already holds the word the speaker replaced (a name, a day, a room), `ValidationGate.writesAgainWithoutField` read its absence from the answer as the field making the writer drop a spoken word. It asked again without the field, flagged that answer the same way, and the app inserted the tidied transcript: what he said, take-back included. The gate recognises a take-back only through its cue list and the punctuation STT-3.7 uses:
   - Cohere Transcribe 2 writes the cue as its own sentence: "Ask Smith. No, wait. Ask Jones." and "push it today. I mean tomorrow." The gate took a cue that opens or closes a sentence for content. STT-3.7's comma form ("No, wait, ask Jones") passed.
   - STT-3.7's cut-off mark ("Priya- I mean Aaron-") did not open a clause, so that "I mean" did not count either.
   - "Not X, Y" ("on Tuesday. Not Tuesday, Wednesday", "Not that one, the Signup screen") was not a cue at all, on either engine.
   - A replacement of a clause's tail ("on the Mac Mini, oh, I mean on the MacBook") was not recognised when it was longer than two words.
2. **The prompt never named "not X, Y" and blurred "I mean".** The rules from #298 listed "scratch that", "wait, no" and "I meant", called "I mean" a filler "that corrects nothing", and ended with "when in doubt, keep both" and a final word-by-word check against rewording. On longer dictations the writer kept "Not the done label, the processing label" and "not this, that" as content.

## Fix

- `PromptV1.rules`: a rule that a spoken correction always replaces what it corrects, with the cues named ("I mean", "not X, Y", "not this, that", "not that one", "no, wait", "sorry", "or rather", "make that", "actually, no"), whatever punctuation the speech model put around them. It also says when "I mean" only goes on with the same point (both parts stay) and when "not" is content ("the blue one, not the red one"). The examples in the rule use other words than the test cases.
- `PromptV1.rules`, the in-between level: grammar slips are fixed (agreement, tense and verb forms, plural), wordy padding and doubled synonyms are trimmed, and a small word the grammar plainly lacks (an article, a preposition, "to", a form of "be" or "get") may be added. Never a subject, pronoun, name, fact, time, or a word in place of a hesitation: "did, uh, sync contacts" never becomes "did we sync contacts". Rewording, synonyms, reordering and summaries stay forbidden. The layout reminder's final check and the examples match.
- `ValidationGate.writesAgainWithoutField`: a "No, wait" that is a sentence of its own, a sentence-opening "I mean", and a dropped clause-opening "not" that negates words said just before ("not Tuesday", "not the Blue Room") or points back at them ("not that one", "not this") now mark the words they replace. A cut-off "word- " opens a clause, "oh" chains into a cue like "uh", and an "I mean" replacement that opens with a word of the clause ("on the MacBook") marks the clause from that word only. Marking only exempts words from the field check. What the gate still catches: "We meet on Tuesday, not Monday, to plan" written "We meet to plan" with "Tuesday" in the field, and "Ask Priya to review it on Monday, I mean, on Tuesday" written "Ask her …" with "Priya" in the field.

## Evidence

Audio: 23 dictations in two Piper voices (en_US lessac and ryan, local and free), 46 clips. The take-backs were cyron's shapes, and there were controls and grammar cases. Each clip was transcribed by both engines:

- Cohere Transcribe 2 Nano: Handy's Q8_0 GGUF (the SHA-256 the app pins), run through transcribe.cpp v0.6.0 built on Linux, verbatim style, language en. That is the library and model file the Mac app runs.
- AssemblyAI pre-recorded STT-3.7 with the app's request (`speech_models` stt-3-7 then universal-2, `language_code` en, no keyterms), on `ASSEMBLYAI_TEST_API_KEY`.

Writer: the app's own prompt and post-processing (eval/promptdump, built on Linux with a NaturalLanguage stub), GPT-6 Luna through OpenRouter with `OPENROUTER_API_KEY`, effort none.

| Scenario (main → this change) | main | branch |
|---|---|---|
| Take-backs dictated into a field holding the replaced word, app's full write step | 11–12/32 right, 10 inserted as heard | 31/32 right, 1 inserted as heard |
| Take-backs, no field text (2 runs each) | 90/96 | 94/96 |
| Grammar and padding cases (2 runs each) | 19/34 | 31/34 |
| Controls ("not the red one", "I mean" as filler, "She said no. Wait …") | 20/24 | 16/24 |

The controls dropped in two cases. "It says transcribing, I mean, it should say writing" lost "it says transcribing" in 6 of 8 calls, against 4 of 8 on main. The sentence can be read either way. STT-3.7's "She said no, wait for her reply …" came back as "She said, no, wait for her reply …" in 2 of 2 calls. Every word was kept, but the comma reads differently. "Did, uh, import meetings … Is merged or not?" was written "Did import meetings from Google Calendar get merged or not?" in 6 of 6 calls: no "we".

The gate alone, fed the right answer with the field: main asked again on 7 of 9 take-backs, the branch on 0 of 9. Both still caught all 3 field-caused drops.

Remaining misses:
- Nano once glued the cue to the words around it ("Tuesday-not Tuesday, Wednesday-I'll bring the contracts.\"") and the gate still took it for content. An unspaced hyphen can't be told from "follow-up".
- "at this point in time" was trimmed in 1 of 4 calls.
- "Assembly AI" for AssemblyAI is a Dictionary matter.

Cost: about 800 writer calls (most of them cached prompt reads), about $0.35 on OpenRouter. This is more than the small number of single calls earlier work used. There was no judged eval. AssemblyAI: 46 clips, about 6 minutes of audio. The audio, transcripts and scripts stay in the orb (`.amp/in/orb-backup/`), not in the repo. They contain no real dictation.

Tests: `ValidationGateTests.testCuesStayInsideTheirSentence` gains the Cohere, cut-off and "not X, Y" shapes (all fail on main) and two that must still be flagged. On Linux the ValidationGate suite passes except two Spanish echo cases, which need Apple's language recognizer and fail the same way on main there. CI runs the full suite on Apple.

## Recheck on the merged head, and what the release check covers

On c4e24b18, a rebuilt promptdump fed the gate the right answers: it asked again on 0 of 9 take-backs and caught 3 of 3 field-caused drops. The full write step with field text came out 29 of 32 right, with 1 inserted as heard (the glued Nano case). Two were writer misses that the gate passed: the writer kept "Mac Mini, I mean, on the MacBook" once and half-applied "Not the blue room, the green room" once. The three branch runs scored 31, 31 and 29 of 32, against 11 and 12 on main. On the grammar cases and controls: 15 of 17 and 7 of 8.

The signed app on the Mac mini was not run. In the app, the writer calls AssemblyAI's LLM Gateway with the stored key, and `ASSEMBLYAI_TEST_API_KEY` has no gateway access: gpt-6-luna and the other writing models returned 400. A test-mode run would have tidied every dictation and never reached the prompt or the gate. cyron's testing-key rule rules out his own key. So the in-app writer path (prompt, gate and insertion on Cohere and on AssemblyAI, with text in the field) goes to the release check on cyron's own setup.

cyron's own 11 Dec dictations were not read. If his misses came from another path (Writing Off, a writer failure), this change does not cover them. History's model ID shows which path ran: "+gpt-6-luna/writing-rules" for the writer.

## December 14: narrow #384 to one extra acceptance

Neon 384z scored `dd8e71f4` 78/100 against `99fadce7` (69,277 input and 57,068 output tokens, weekly quota 36% to 35%, five-hour 96% to 93%). The four 384y cases passed, but the full version accepted Kiran for Karan and lost a repeated Stacy. It also rejected valid combinations of agreement and spelling changes, repeated lead words, a dropped “So” and O'Brien. The release owner ended that version after three Mediums and one Low.

We restarted from `99fadce7`. Only the missing-name rejection can change. One “X, I mean Y” can become Y in place, with an exact single-name Dictionary rule as the only spelling alternative. No other edit earns an exception. This leaves main's accepted grammar and punctuation edits alone. The Linux cue test failed both checks on main for “Please ask Arun to review the file.” and passed with the exception. The English-only stub still fails the two known Spanish echo assertions. The cut-back needs its own Neon review before release.

On the Mac mini, the tests alone failed 13 assertions on `99fadce7`. Both gate checks rejected the Arun reply. All five service cases restored “Priya, I mean Lakshmi” and showed a changed-content notice. Patch `33e7ffda` passed 102 tests, including both #391 service tests. The five replies kept “Lakshmi” in place without a notice. The runner removed the worktree and released the queue slot.

## December 15: preserve spelling instructions and warnings

Neon 384cut scored `f6b76cee` 82/100 against `99fadce7` (103,304 input and 41,528 output tokens, weekly quota 34% to 34%, five-hour 90% to 86%). It closed the 384z cases but found that the gate ignored spelling notes and lost the warning when the Dictionary guard put “Priya, I mean” back before Chaitanya. We closed #384 without merging for 0.17.0 (104) and reopened it after publication on `7855f3c0`.

Both writer checks now skip the exception for spelling notes and share the final replacement step's active rules. The gate checks whether the Dictionary guard would keep the mapped name before allowing an exception. On Linux, both checks failed for “Smith with a Y”, “Laxmi, spelled L A X M I” and Chai → Chaitanya before the fix. All six assertions passed afterwards, and the ordinary Laxmi → Lakshmi correction still passed.

On the Mac mini, the new tests failed nine assertions on the rebased cut-back: six gate decisions and three missing notices. Patch `cefb3cab` passed all 102 focused tests. The Chai fallback kept “Please ask Priya, I mean Chaitanya to call Maya today.” with the expected warning. The runner removed the worktree and build products and released the queue slot.
