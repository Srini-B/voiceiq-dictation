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

## 2026-12-13: Names lost after a pause

Neon's review of 0.14.0 found two cases where #350 let the writer drop a name already in the field. In "I spoke to Devika, I mean, to be honest it went well", the writer kept both uses of "to" but changed Devika to "her". In "We meet on Tuesday, not on Monday, to plan", the gate took the shared "on" as evidence that the speaker had corrected Tuesday. Both answers now trigger a retry without the field.

Both new assertions failed against `84ed6aff` and passed with the fix, along with every existing row in `testCuesStayInsideTheirSentence`. The Linux SwiftPM run used an English-only recognizer and an explicit tuple type in the scratch copy of `SpokenWords`. Only the two Spanish echo assertions failed on both runs outside the cue test. We skipped the unrelated Roman-script test. No writer calls or prompt changes.

Codex caught a regression in #384. The gate rejected "I tested it on the laptop" because the writer kept "I tested it" when replacing "on the Mac Mini". The gate now checks only the part the speaker corrected. The laptop case failed on `b0f24510` and passed after the change, alongside both dropped-name cases.

Neon scored `2cfae6bd` 74/100. Three Medium findings showed that counting words across the answer and looking for capitalized replacements rejected genuine corrections and missed a dropped Devika before an unrelated Arun or CI. A Low showed that "next" alone could link "not next Monday" to "next Tuesday". All 12 examples failed on that head. The fix checks the actual join in longer tail corrections, leaves short substitutions alone, and requires all significant negated words to refer back. All 12 now pass in the Linux cue test.

Review cost from `voiceiq-c54f-384.json`: 112,368 tokens (66,046 input, 46,322 output including 43,321 thinking), 215,866 cache reads. Weekly quota went from 87% to 86%, five-hour quota from 48% to 44%.

Codex found that the join rejected "build 5" for "build five". Both that example and "build twenty five" written as "build 25" failed on `2aafe0c0`. They now pass with the gate's existing `openingNumber` parser applied to both sides of the comparison. This changes only the comparison, never the inserted text.

On `a87401e4`, adding a missing article in either half of the correction broke the match. Both cases now pass. The comparison allows the small grammatical insertions in `PromptV1` but still catches a missing Devika when the answer adds both "the" and "her".

On `639953a5`, Codex found that correcting agreement earlier in the sentence still broke the match. The gate now checks the last meaningful word before the replacement instead of matching the entire prefix. It also compares spoken and written numbers on both sides of "not", after recognizing references such as "that one". The agreement, tense and mixed-number cases failed before the fix and passed afterward. A contrast between room five and room 6 still catches a dropped Priya.

On `88dd17b6`, "not that one for the meeting" and "not this one for 5 people" failed because the gate read "one" as 1. Both now pass. The gate still checks the modifier and still treats "room one" as a number, so neither an unrelated Monday nor a different room hides a dropped name.

On `2a7a7580`, Codex found the same ambiguity in "the Blue one" after "Blue Room". The gate now checks the word that followed the modifier earlier in the clause before reading "one" as a number. The two Blue Room corrections failed before the fix and pass now. The room five versus room one and Blue versus Green controls still flag a dropped Priya.

On `16f7ea6b`, Codex found that "please" counted as part of a room name and that changing "crash" to "crashes" at the correction boundary broke the match. The gate now ignores courtesies when comparing negated words. It accepts a one-word repair at the boundary when the preceding word matches, without treating a new pronoun or number as a verb repair. The two reported cases and a tense correction failed before the fix and now pass.

On `8f7a60c6`, a verb or plural repair inside the replacement still broke the match. Both cases failed before the fix. The gate now checks whether the writer removed the old phrase's distinctive words, kept just one occurrence of the repeated opener and retained part of the replacement. This replaces the special case for a repaired verb. Both corrections now pass, and a filler followed by a grammar repair still exposes a dropped Devika.

Neon scored `bf9a0d0f` 76/100. Counting a repeated word across the answer missed deletions at clause breaks and rejected corrections when the word appeared elsewhere. The review used 132,691 tokens (87,468 input and 45,223 output, including 41,508 thinking), with 235,311 cache reads. Weekly quota went from 80% to 79% and five-hour quota from 21% to 18%.

The gate now pairs spoken and written words in order using Swift's `difference(from:)`, as in #388. It checks the written clause at the correction and realigns after removing withdrawn words. A later mention of Devika cannot cover a missing earlier one. The negation check distinguishes numeric "one" from "that one", keeps contrasts such as "before" and "after", and compares spoken scales and ordinals with digits.

Of 21 cases covering the six findings, 19 failed on `bf9a0d0f` and two were controls. All now pass in `testCuesStayInsideTheirSentence`, including the earlier review cases. The broader Linux run still failed only the two Spanish echo assertions with the English-only stub. No writer calls ran.

Codex found that `0daa06f5` rejected the writer's cleanup of "Ask Priya Priya to review it." The single name, full name and repeated phrase all failed before the fix. The gate now accepts one retained copy of an immediately repeated word or phrase in the same sentence. The cue test passes, including controls that lose both copies or drop a separate mention.

On `110626eb`, Codex found that "Monday, I mean, five thirty" written as "5:30" left no matching word after the cue. That case and three other numeric replacements failed before the fix. The gate now compares the normalized replacement at the gap between matched words. The cue test passes, and a different time or a time in a separate sentence still exposes a missing name.

Neon scored `3d164193` 78/100. All 12 earlier findings closed. Three Mediums and one Low remained. The review used 154,499 tokens (93,454 input, 61,045 output including 57,565 thinking), with 583,378 cache reads. Weekly quota went from 77% to 76% and five-hour quota from 10% to 6%.

The release owner extended the exact-name rule to #384. VoiceiQ gives up the writer's polish when it cannot verify a name. The gate now checks the aligned spelling even in an empty field, and sends an uncertain answer directly to the existing tidy route with its notice. An unverified change from Horhay to Jorge mid-sentence and a missing n in Hanna now take that route. A spoken take-back still allows a name to go.

All 11 review examples failed before the change and pass now. Repeated openers no longer skip the name being replaced. The gate checks the gap at the correction instead of guessing which pronouns or paraphrases might replace a name. It distinguishes "version one" from "the Blue one". In the Linux run, only the two known Spanish echo assertions failed with the English-only stub.

The queued Mac mini replay parsed all seven recorded replies on `a986e683`, `3d164193` and `689daca6`. Neither gate check rejected any of the seven on any revision. All were spelling examples with an empty field. They cannot estimate the rejection rate for field-aware dictation. Only `689daca6` rejected the separate control where "Ask Devika to join" became "Ask her to join". No writer calls ran.

Apple CI on `689daca6` rejected five valid Mac Mini corrections that passed on Linux. Swift can match either copy of "on the" when an earlier word changes. The gate now assigns each word in the common subsequence to the earliest available spoken occurrence. This keeps a repaired verb or number before "on the" outside the correction gap.

The Mac mini confirmed that `ab95a5b4` fixed four of the five. For "ran test on the Mac Mini" → "ran the test on the laptop", Apple Swift 6.4 matched "the" and counted "test" as a new word. Linux matched "test". When either match keeps the same number of words, the gate now prefers the earlier spoken content word over a word the writer can add. The cue test passes on Linux with the original expectations.

On `eba2461f`, Apple accepted all five corrections and all seven recorded replies. CI passed on rerun after an unrelated playback timing failure. CodeRabbit found that a negated number could refer to a different sentence, a semicolon could join two names as a stutter, and the gate could lose or miscase a spelled name or Dictionary term. Eight assertions failed on that head and now pass. The gate uses the preceding clause's normalized words and their original positions, and checks the spelling the prompt asks for. The exact-name rule still applies in Roman mode. A script change alone cannot verify a name.

The gateway eval now checks every first answer, even with no field. The old binary result could charge for a retry when the app would tidy immediately. An offline replay exercised all three decisions, accepted and rejected retries, and screen and Dictionary context with the Swift promptdump and a stand-in for the writer. The seven recorded replies passed both checks. No paid calls ran. The Linux gate run failed only the two known Spanish echo assertions.

Neon scored `74580b4b` 72/100, with five Mediums and three Lows. Fourteen earlier findings closed and two remained partial. The review used 205,059 input and 70,297 output tokens. Weekly quota fell from 75% to 73% and five-hour quota from 94% to 88%. The release owner paused changes to spoken corrections pending a decision on name retention.

The Dictionary finding was independent. Both "Voice IQ" → "VoiceiQ" and "Laxmi" → "Lakshmi" failed the first and retry checks before the fix. The gate now compares the transcript and answer after applying the user's explicit replacements, while protecting spoken spelling notes. The Linux regression and existing cue tests pass. The broader Linux run still fails only the two known Spanish echo assertions.

On 2026-12-13 the release owner confirmed that genuine corrections must still work. On `1a74f506`, the Mac mini accepted all seven recorded empty-field spelling replies on both paths. It accepted five Mac Mini corrections and both explicit replacements, and rejected the three omissions. No writer calls ran.

After the rebase onto #388 (`9c347c56`), the gate shares the Dictionary's word alignment. A dropped cue needs a replacement at the gap. A correction from Priya to Arun cannot also withdraw Devika in "Ask Devika to contact Priya, I mean Arun". The new review cases failed before the change. The cue and Dictionary tests pass on Linux. Only the two Spanish echo assertions failed with the English stub. The tests also record three cases where the gate gives up the writer's formatting: a split Dictionary name, a spelling instruction across tokens and a transliterated name. The currency limit still applies.

CI passed on `a834e739`. The Mac mini passed all 28 focused tests and rejected only the three omissions in 17 offline cases. Codex then found two mismatches. The gate rejected "Stand-up at 9." for the lowercase rule "standup" → "stand-up" and accepted the wrong case for "STANDUP". The five failing assertions now pass with the engine's case propagation. The eval also kept "Shah to review it." after echo removal split "Priya Shah". The offline gateway check now returns the full tidied transcript with `as_heard` for the split and keeps the same answer without that flag after "Notes.".

The Mac mini passed 30 focused tests on `9cc8608b` and confirmed both split-name outcomes. Codex found that the gate still required Arun in the answer after "Ask Priya, I mean Arun, I mean Devika". Three valid chains failed on both answer paths, with and without a field. They pass on Linux after resolving the last correction first. The checks still reject a missing bystander, a stale intermediate name and a date substituted for a name.

CI and the 30 focused Mac tests passed on `40760f98`. Codex found that the single-name check rejected a whole instruction after "scratch that". Both that example and a "No, wait" replacement failed on both paths before the fix. The gate now distinguishes a whole instruction from a partial correction. Both pass on Linux, and the controls reject losses in the earlier sentence, retained prefix and new instruction.

On `fd966cb9`, Codex found that a Dictionary entry for "Priya Shah" prevented the speaker from correcting Shah to Patel. That case and a hyphenated name failed both checks before the fix. The gate now checks each retained part against the Dictionary spelling. The offline eval kept "Priya Patel" and "Lee-Ann Patel" on both paths. The cue test still rejects a lost hyphen, wrong case, missing replacement or split caused only by echo removal.

On `5eb05337`, Codex found that the gate treated "p m" and "PM" as different replacements. Three valid times failed on both answer paths with and without a field. The gate now joins those letters only after a number. The Linux cue test accepts the three times and rejects changed minutes, an AM/PM swap and a missing PM.

CodeRabbit found eight more cases on the same head. Linux reproduced lost adjacent names, a repeated name across a colon, an explanation mistaken for a correction, a spelling override that covered a whole name and a screen spelling with the wrong case. The cue tests now pass, including explanations that share "I" or "to" with the original sentence. Only the two known Spanish echo assertions failed with the English stub.

The other three findings concerned the eval. The offline check now reports "Open VoiceiQ." whether the writer returned "Voice IQ" or "VoiceiQ", and keeps "Smyth" despite a conflicting rule. The `9c347c56` promptdump previously triggered an unknown-decision error. Its own `again` response now drives the baseline. The historical binary kept an unchanged answer, requested a fieldless retry for a lost name and skipped that retry without a field. No paid calls ran.

On 2026-12-13 Neon scored `5eb05337` 68/100 (384f, two High, six Medium and three Low). The review used 236,998 input and 86,188 output tokens, 323,186 total. Weekly quota went from 72% to 70% and five-hour quota from 83% to 76%. The review blocked the merge. In particular, the answer "Ask the budget" could hide a lost Devika because the answer itself determined how far back the correction reached.

The release owner chose a spoken anchor and a single-item fallback, with closed exceptions for collective recipients and numeric labels. The Linux run reproduced the dropped names, rejected valid chains and sentence-case changes, and missed a retained "old key". The new cue checks pass on both answer paths. Only the two baseline Spanish assertions failed with the English stub. The offline replay kept all seven recorded spelling answers. The shared app and eval check preserved VoiceiQ without restoring Slack, respected a spoken spelling over a conflicting rule and inherited a new paragraph across a retry. No paid calls ran.

CI and all 32 focused Mac tests passed on `e14ba1c0`. The Mac replay rejected only the three omissions in 17 cases. When echo removal split Priya Shah, Tidy repeated the field prefix "Ask Priya". Codex found two other false rejections: a final deletion without replacement and a punctuation repair inside a correction. Both failed on Linux before the fix. The cue tests now accept the deletion, comma and sentence break while rejecting a partial deletion, a lost earlier name and a missing conjunction without a sentence break. The English stub still failed only the two Spanish assertions.

CI and all 32 focused Mac tests passed on `3c732075`. The 17 replay outcomes and split-name limitation were unchanged. Codex found that the Dictionary entries "Visual Studio Code" and "code" required two spellings at the same position. Seven Linux assertions failed before the fix. The longer term now decides the shared word's case in either entry order. Both answer paths pass, and the checks still reject a missing standalone "code", a dropped "editor" and a changed connector.

CI and all 32 focused Mac tests passed on `59f19f04`. The Mac replay again rejected only the three omissions. Codex found that the gate treated Dr. and Priya as separate people. Linux rejected both "Dr. Priya, I mean Ms. Devika" and "Prof. Priya, I mean Arun" before the fix. Both now pass on both paths. A title still cannot excuse dropping a second person or replacing the name with "her".

CI and all 32 focused Mac tests passed on `32f46cb0`. CodeRabbit found that reversed room and floor numbers, a clock time and a repeated full name across clauses could hide a lost name. The cue tests now reject all three and keep a restored list number. No speech again reaches the service as empty text. The Linux run failed only the two baseline Spanish assertions. In offline replay, malformed and artifact-only replies fell back to Tidy, no speech inserted nothing, and a simulated nine-second retry returned Tidy at the eight-second deadline.

On 2026-12-13 Neon scored `877ed13b` 74/100 (384g, two High, two Medium and two Low). It used 294,776 input and 81,266 output tokens, 376,042 total. Weekly quota went from 70% to 68% and five-hour quota from 100% to 92%. CI, Codex and 32 focused Mac tests passed. CodeRabbit rate-limited the review. The release owner blocked the merge and moved correction decisions ahead of writing because the answer could still justify its own omission.

In offline replay, `877ed13b` accepted both "Rely on her" without Priya Shah and a new sentence about Arun without Devika. The resolver leaves those transcripts intact, so both answers now use Tidy. A clear Devika → Arun correction survives fallback. The same replay changed "Ask Priya Ask Priya Shah to review it." to "Ask Priya Shah to review it." and kept lowercase pm and VoiceiQ next to Webb. Three offline doctests failed on the old binary. All 12 passed after the change. A simulated OpenRouter request made one attempt before the fix and took the fieldless retry afterwards. The Linux run failed only the two baseline Spanish assertions. No paid calls ran.

On December 13, both Codex examples failed on `0de6c170`: the resolver left “Monday on Tuesday” and deleted the start of a quoted example. It now replaces the complete calendar phrase and uses the same quotation state as Tidy. Offline replay accepted both corrected answers and produced the same text on fallback. The cue tests and all 12 writer doctests passed. The two Spanish assertions still fail with the English-only stub.

CI, 32 Mac tests and 119 offline checks passed on `7793738a`. CodeRabbit and Codex found that “not Priya” changed Arun, “Ask May” could lose May and “March fifth” left March behind. Offline replay reproduced all three. The resolver now checks the words it removes, and the gate protects capitalized months. It also uses the prompt’s field snapshot and checks the insertion line before counting a name already in the field.

All 22 offline doctests passed, including withdrawn spellings, blank replies and retry accounting. A simulated nine-second retry held its worker until it finished, used Tidy after eight seconds of simulated insertion time and counted both charges. This replaces the earlier check that the worker returned at eight seconds, which let the next request overlap a late one. The Linux gate run failed only the two known Spanish assertions.

On `dd39f06e`, CI and 33 Mac tests passed, but Codex found that correcting “(Priya)” to “(Arun)” left an extra opening parenthesis. Offline replay reproduced the same bug with quotes. The resolver now moves paired delimiters with the item. Tidy and the writer gate agreed on all six replay cases, including a correction inside parentheses and a name followed by a retained instruction.

On `2fe02b80`, CI and 33 Mac tests passed. Offline replay reproduced both Codex findings: “Priya Devika Rao” and “Dr. Ms. Devika” appeared in Tidy, and the gate rejected “files are” and “April 6”. The resolver now keeps an ambiguous opening pair as spoken without a matching Dictionary term, replaces a title with its name and keeps the verb in “Ask Devika Rao”. The cue tests accepted both formatting changes and rejected a changed tense or day. All 22 doctests passed.

On `a3068cbc`, CI and 33 Mac tests passed. Codex found that “I mean to be fair” erased “to the team” and “I mean in general” erased “in storage”. Offline replay reproduced both deletions. Short phrases without names or calendar matches now need explicit negation. Replay kept both asides intact and still resolved the laptop, Arun and “not that one” controls. The cue tests and 22 doctests passed.

On `42e0ed8e`, CI and 33 Mac tests passed. Offline replay confirmed Codex’s “March Tuesday” finding. The resolver now keeps the month only for a day-only correction and drops “on” before relative dates. The gate and Tidy agreed on 16 date pairs. The cue tests and 22 doctests passed.

On `bd410314`, CI and 33 Mac tests passed. Codex found “1,2,000” and “next tomorrow” in fallback. Offline replay reproduced both. Grouped amounts now stay together and relative dates replace incompatible modifiers. Replay kept $50,000, rejected $60,000 and produced “Meet tomorrow.” after both “next Monday” and “on the fifth”. The cue tests and all 22 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `fcf95d34`, CI and 33 Mac tests passed. CodeRabbit flagged six correction cases and two eval differences. The cue tests now cover contractions inside single quotes, padded pairs, May as a recipient, signed negation, percentages and signed currency. All passed after the fix. Only the two baseline Spanish assertions failed on Linux. All 24 writer doctests passed. An offline probe returned a blank answer, retried with the field and then triggered a fieldless retry. The last call waited for Tidy before returning. Tidy ran at eight seconds and the worker counted all three charges. No writer service was called.

On `d20ad912`, CI, 33 Mac tests and 63 replay cases passed. Codex found that Tidy inserted “minus six” and “one point two” after corrections to six and two. Five new assertions reproduced partial replacements. The resolver now includes spoken signs, decimals and conjunctions within a number. Nine offline checks kept the intended writer answers, including the controls for subtraction and separate amounts. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `4809d951`, 33 Mac tests and 65 replay cases passed. Codex found that “Ask Priya to call her, I mean Devika” changed the caller to Devika. The resolver now leaves Priya in place when a personal pronoun or a group could be the recipient. Offline replay preserved five ambiguous instructions in the prompt and Tidy and still corrected “review it on Monday”. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `76d1dba7`, CI, 33 Mac tests and 68 replay cases passed. Codex found that a comma before the year left the old month and day in place and a bare amount lost the currency. Both failed in the cue tests. After the fix, ten offline checks agreed across prompt, Tidy and gate, including a year-only edit, a change to euros and a signed amount. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `131c6411`, CI, 33 Mac tests and 74 replay cases passed. Codex found that “5%, I mean 6” lost the percent sign. Four assertions failed before the fix. The resolver and gate now read the same percent suffix. Eight offline cases passed, including explicit changes between percentages and dollars. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `dcc142ea`, CI, 33 Mac tests and 78 replay cases passed. Codex found that “5 PM, I mean 6” lost PM. Four assertions failed before the fix. The resolver now leaves the time qualifier outside the replaced span for a bare hour. Seven offline checks passed after correcting a doubled period in the expected “P.M.”. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `898c90af`, CI, 33 Mac tests and 84 replay cases passed. Codex found that the single-number check missed “6:30”. Five assertions failed before the fix. The resolver now checks the hour and optional minutes separately. Seven offline cases passed, including spoken minutes, an explicit AM override and 18:30. The cue tests and 24 doctests passed. Only the two baseline Spanish assertions failed on Linux.

On `e06acd76`, CI, 33 Mac tests and 93 replay cases passed. Codex found that As spoken removed a repeated field prefix with writing off. An isolated Swift check returned “the file?” for both styles before the fix. As spoken now keeps “Can you send me the file?” while Sentences still returns “the file?”. The service test covers both styles with the same focused field.

### 2026-12-13: Only adjacent names can be taken back automatically

Neon 384h scored `82c80513` 62/100. It closed 41 findings and found four High, four Medium and three Low. The review used 239,848 input and 88,959 output tokens (328,807 total). Weekly quota fell from 68% to 66% and five-hour quota from 92% to 83%.

The broad resolver could turn “Ask Priya to meet on Monday, no wait, Tuesday” into “Tuesday.” The replacement now needs a complete adjacent name on the left. The writer handles other shapes. If the reply loses a protected name, Tidy keeps the original instruction. This supersedes the earlier calendar, amount, restart and partial-name rules. We also fixed modal May and protected spoken spellings against both explicit and sound-alike replacements.

The service test replays all 85 original cue rows with fixed replies and checks the inserted words and notice. The Linux gate replay kept 40 replies, requested 21 retries and sent 24 directly to Tidy. Only the two known Spanish assertions failed with the English stub. All 25 offline writer checks passed. No paid writer calls.

On `91ffbfa7`, 66 Mac tests passed and the independent Mac replay matched all 85 rows. The name gate does not check time qualifiers: the replay accepted “6:30 AM” after “Meet at 5 PM, I mean 6:30.” Codex found that straight single quotes allowed the resolver to remove quoted names. Three quote cases failed before the fix. The prompt and Tidy now keep the quoted instructions, and corrections after contractions, possessives and closed quotes still work. The 85 gate outcomes stayed the same.

On `4fa0873e`, all 66 Mac tests and 85 fixture checks passed. The Mac replay showed that Sentences added a second period after a closing single quote. The rejected-reply doctest failed before the fix. Tidy now preserves punctuation just inside straight and curly single quotes and still adds a period after a possessive apostrophe. All 27 offline checks passed.

On `44e515b0`, 81 Mac tests and the 85-row replay passed. Codex found that the gate rejected “Stacy” → “Stacey” before the Dictionary check and lost the writer's “9”. Both field states and the offline replay failed before the fix. One aligned name now accepts a unique folded Dictionary spelling. The stricter check still rejects Karan → Kiran, competing spellings and a name moved elsewhere. All 28 offline checks passed. We retained the release owner's accepted Roman-mode limitation: “Анну” → “Annu” falls back because a script change alone cannot verify identity.

On `d98ba0ee`, the Mac passed 81 tests, 85 fixtures and 28 offline checks. Codex found two more losses in the shared correction span. It consumed “Choose” and “Select” as first names and treated the minus in “I mean -5” as punctuation. Five new offline checks failed on that head. The resolver now keeps selection commands outside the name and uses the gate's numeric prefix for signed labels. All 33 offline checks and the 85-row replay passed in the orb. Only the two known Spanish assertions failed with the English stub.

On `e6f133c7`, the Mac passed 81 tests, 85 fixtures and 33 offline checks. Codex found that a possessive closed a literal quote early and “Seriously” replaced John. Five assertions failed before the fix. The quote reader now sees the original text beyond each token, and the resolver uses `SpokenMarks` exclamations to exclude asides. Both quote styles and the John example kept the original and rejected the deletion with and without a field. All 12 `kept-swap-` cleanup examples, 85 replay rows and 33 offline checks passed in the orb. The two baseline Spanish assertions still failed with the English stub.

On `596c00d1`, the Mac passed 81 tests and 331 cleanup cases after excluding the three Hindi rows from the scratch bundle. Codex found that a comma in “Ask Priya, Priya to review it” blocked stutter cleanup. Both gate paths rejected the comma and dash examples in three field states. The gate now requires the surrounding instruction to stay aligned across the pause. A separate mention, a semicolon or a missing command still blocks cleanup.

On `adcf7550`, the Mac passed all 16 paused-name checks. Codex found that capitalized “AND” joined two recipients into one name. The resolver dropped PRIYA and the gate rejected the correct reply. Fifteen assertions failed before the fix. Connectors now separate inferred names regardless of case. The cue tests, 85 fixtures and 33 offline checks passed in the orb. Both gate paths retained the first recipient with and without a field or Dictionary entries. Only the two baseline Spanish assertions failed with the English stub.

### 2026-12-14: Keep term boundaries through corrections

Neon 384i scored `5512b6da` 68/100 with three High and three Medium findings. It closed all four prior Highs and 51 of 52 prior findings. The review used 310,394 input and 84,975 output tokens (395,369 total). Weekly quota fell from 66% to 64% and five-hour quota from 100% to 92%.

The resolver now uses exact Dictionary spans, excludes spelling units, and infers names only in mixed-case text. Neither the app nor the replay treats a rule's input as a Dictionary name. The gate checks aligned occurrences even when recognition omitted punctuation. Only an omitted prefix counts as already inserted. Tidy and the writer strip the same repeated field fragment. May needs an adjacent day or year to count as a month.

The first replay of the new assertions failed 72 times on `5512b6da`. The expanded cue test passed after the fix. The 85 fixtures still gave 40 keep, 21 retry and 24 Tidy. All 33 offline checks passed. Only the two baseline Spanish echo assertions failed with the English stub. No paid calls ran. The merge still needs a fresh Neon decision.

### 2026-12-14: Leave uncertain surname boundaries intact

CI and the Mac replay passed on `6087f92f`, but Codex found that the resolver produced “Ask Juan de la Arun.” Four cases with “de la”, “de los”, “van der” and “von der” reproduced the error. The resolver now leaves these corrections alone unless it recognizes the whole name. All four cases passed with and without a full Dictionary entry. The 85 fixtures and 33 offline checks passed again.

Codex found a second boundary on `b2194395`. The period in “Ask J. Smith, I mean Arun” started a new clause, so the resolver returned “Ask J. Arun.” It now leaves a surname after a dotted initial alone. Four cases failed before the change and passed afterward. Full Dictionary matches still yielded “Ask Arun.” The 85 fixtures and 33 offline checks passed.

The Mac replay on `d88c0ee9` showed that the writer could still return “Ask J. Arun.” The gate treated Smith as the start of a sentence and skipped its name check. The resolver and gate now share the same initial check. All four hybrids failed in three field contexts before the fix. All 12 now fall back to Tidy, and the unchanged transcripts pass. The offline replay and 33 doctests passed.

### 2026-12-14: Keep quoted corrections inside the quotation

The Mac passed all 96 surname checks on `29484973`. Codex then found that removing an opening quote exposed a second “I mean” to the resolver. Seven delimiter cases failed before the fix. The resolver now skips edits that would consume a delimiter between names. Tidy also stops adding a second period after `.»`. Five quote styles preserved the transcript in both Tidy and the rejected-reply fallback. The 85 fixtures and 33 offline checks passed.

### 2026-12-14: Allow verified spellings and numbers after labels

Codex found two false rejections on `20839035`. The gate lacked screen evidence for “GitHub” and “Ramakrishnan”, and it treated “Twelve” after “Plan A.” as a surname. The gate now checks the exact screen spelling at the aligned position and excludes numbers from the dotted-initial inference. Eight assertions failed before the fix and passed afterward. A different name, a partial screen match and a join across a comma still fail. The 85 fixtures and 33 doctests passed.

### 2026-12-14: Keep ambiguous Dictionary names and verify currency qualifiers

The Mac replay on `22d08654` confirmed the screen and label fixes. It also found that listing only “Devika” produced “Devika Arun” after a correction to “Devika Rao”. The resolver now preserves the transcript in that ambiguous case. It cannot extend the listed term to cover Rao or replace Rao alone.

Codex also found that the name check rejected ₹600 and ¥3,000 when the speaker said the currency's country. The gate now checks the whole amount, symbol and position. Seven assertions failed before these fixes. The cue test, 85 fixtures and 33 offline checks passed afterward.

On `e61cd883`, Codex reproduced “Ask Devika Arun” when only Rao was listed. The resolver now checks the boundary for both listed and inferred names. It preserves the transcript when either part is listed separately. A listed mixed-case identifier after a recipient in “Send Priya VoiceiQ” remains a separate object. Eighteen assertions failed before this fix. The cue test, all five Dictionary configurations in the offline replay, the 85 fixtures and 33 doctests passed afterward.

### 2026-12-14: Check each removal and count names after formatting

Neon 384j scored `c7fca107` 74/100 with two High, three Medium and one Low. It closed 56 of 58 earlier findings. The review used 219,865 input and 76,797 output tokens (296,662 total). Weekly quota fell from 64% to 62% and five-hour quota from 92% to 85%.

The resolver could remove a command with a name, and the gate could mistake a second mention for a stutter. The resolver now checks the token change before accepting each correction. It leaves adjacent names, mismatched Dictionary case and unlisted all-caps words intact. This retires the “Send Priya VoiceiQ” exception. Both writer attempts and the shared app and replay fallback count whole names across the join. A normalized field echo must continue where the speaker left off.

The new examples failed 109 assertions on `c7fca107`. The expanded cue test, 2,400 generated insertions, 85 replay cases (40 keep, 21 retry, 24 Tidy) and 33 offline doctests passed in the orb. The English-only Linux stub still fails the two baseline Spanish echo assertions. No paid calls ran.

On `ad188df4`, both Mac builds, 85 tests and 331 cleanup cases passed. Codex found that counting a removable “Hi Priya,” twice discarded the writer's “3:30 PM.” Three assertions failed before the fix. Both attempts now count copies after echo removal. Offline replay kept the formatted time and rejected a second Priya inside the message. The generated cases, 85 replay decisions and 33 doctests still passed.

### 2026-12-14: Keep clause openers and remove greeting restarts

Neon 384k scored `da250e6c` 76/100. It closed or superseded 62 of 64 earlier findings and reported one High, two Medium and two Low. The review used 272,211 input and 88,186 output tokens (360,397 total). Weekly quota fell from 62% to 60% and five-hour quota from 85% to 77%.

The resolver now keeps the opening command in “Note: Ignore Priya, I mean Arun” and refuses to replace parts of compounds. The release owner chose to treat an unlisted clause opener as an ordinary word. That keeps “Ask Arun” possible but leaves an ambiguity: “Priya Shah, I mean Arun” can become “Priya Arun” when the full name is unlisted. A listed full name resolves as a unit.

The gate checks new names, counts phrase restarts separately and distinguishes “Hope” from “hope”. The writer and Tidy now start the body after an existing mail greeting without repeating it. The new examples failed 54 assertions on `da250e6c`. The expanded checks passed in the orb, including 2,976 generated insertions, 80 compound boundaries, 36 doctests and 85 fixtures (40 keep, 21 retry, 24 Tidy). Only the two baseline Spanish checks failed with the English stub. CI job 151374866849 confirmed that the package suite already runs `testProtectedNamesSurviveInsertion`.

### 2026-12-14: Keep ambiguous first names intact

On `8f290616`, the resolver produced “Priya Arun” and “Rahul Arun” and the gate accepted both. The release owner narrowed the exception to the 20 commands and greetings in [Spoken corrections](../docs/design/architecture.md). Both unlisted full names now stay as spoken. Listing the full name permits the swap. The generator checks 72 combinations of two names, nine boundaries and four markers.

Codex also reproduced a rejected “Ask Arun to review it” without a comma after Arun. The resolver now recognizes the name before that instruction and the gate rejects a changed instruction. All 40 offline doctests passed. The 85 fixtures gave 39 keep, 22 retry and 24 Tidy. Only the two “Tag” rows changed: Tag is outside the list, so both fallbacks preserve the transcript. The English stub still fails the two baseline Spanish assertions.

### 2026-12-14: Keep fractional digits after a correction

CI and the Mac checks passed on `9782c240`. Codex found that “Ask Priya, I mean Arun to read chapter one point two” rejected “Ask Arun to read chapter 1.2”. The same comparison accepted a change from 1.02 to 1.2. Six assertions failed before the fix. Comparing fractional digits separately fixed all six, including the sign and percent controls. The 85 replay decisions stayed unchanged, and all 43 offline doctests passed.

### 2026-12-14: Allow “and” inside a formatted amount

CI and the Mac checks passed on `928abe86`. Codex found that the gate rejected “$305” because “three hundred and five dollars” lost “and”. Six checks reproduced the rejection with and without field text. The gate now compares the full instruction after number conversion instead of counting the converted words as missing. Changed amounts and dropped conjunctions between instructions still fail. All 46 offline doctests passed and the 85 replay decisions stayed unchanged.

### 2026-12-14: Carry verified money through the instruction check

CI and Mac checks passed on `1befaaf4`. Codex found that the instruction check counted “Indian” again after the currency check verified “₹600”. It also read “nine pounds fifty” as two amounts. Ten assertions reproduced these failures across five amounts and two field states. The instruction check now uses the verified country positions and reads a final two-digit amount after the currency as minor units. Changed values, symbols, percentages and amounts split by a comma still fail. All 48 offline doctests passed. The 85 replay decisions stayed unchanged.

### 2026-12-14: Compare spoken breaks line by line

CI and all 40 Mac currency checks passed on `eff9c61f`. Codex found that converting “New line” after a corrected instruction triggered Tidy. Six assertions reproduced the failure for three commands in empty and populated fields. The gate now compares each line after applying the existing layout rules. Missing or misplaced breaks, changed instructions and a literal “a new line” still fail the negative checks. All 49 offline doctests passed. The 85 replay decisions stayed unchanged.

### 2026-12-14: Keep measurement units after a correction

CI and all 38 Mac layout checks passed on `38eb327b`. Codex found that “five milligrams” rejected “5mg” after a name correction. Twelve checks reproduced the problem across six metric formats and two fields. Comparing the exact unit and amount now accepts both attached and spaced abbreviations. All 20 negative controls rejected the incorrect replies. The 85 replay decisions stayed unchanged and all 52 offline doctests passed.

### 2026-12-14: Check capitals on both writer attempts

CI and Mac checks passed on `f820677f`. Neon scored 384l at 74/100. It closed or superseded 67 of 69 earlier findings. Finding 11 from 384h and finding 3 from 384k remained partly open. `voiceiq-c54f-384l.json` recorded 243,102 input and 81,296 output tokens (324,398 total). Weekly quota fell from 60% to 58% and five-hour quota from 100% to 93%.

The writer could add a name at a sentence boundary or hide it in capitals or mixed case. Both attempts now check those words against the source and count names copied from the field. The generated cases include Morgan, Notify Morgan, OAuth, IBM and iCloud. Other checks cover padded greetings, cues after a spelling note, Writing Off with As spoken, and dotted identifiers. Codex's “two oh five p m” example now accepts “2:05 PM” after a correction and rejects a different hour, minute or meridiem.

All 56 offline doctests passed. The Linux replay kept all 85 decisions unchanged (39 keep, 22 retry, 24 Tidy). Only the two known Spanish echo assertions failed with the English-only language stub. No writer calls ran.

### 2026-12-14: Keep unit capitals and Messages styling

CI and the Mac checks passed on `92329513`. All 500 historical outputs matched `f820677f` (63 keep and 37 Tidy across 100 cases). Codex found that the capitals check rejected “5mL” and “5L”, and Messages inserted “Ask Arun.” instead of “ask Arun”. The new assertions reproduced both failures. The gate now compares the full instruction for uppercase units. Messages counts commands separately so it can lowercase them without relaxing the name check. All 58 offline doctests passed and the Linux replay matched all 85 prior decisions.

### 2026-12-14: Allow paired agreement edits after a correction

Codex found that `782cd8af` rejected the prompt's “if these tests fail” edit only after a name correction. Four assertions reproduced the problem in empty and populated fields. The follow-up accepts the paired change to the demonstrative and verb while keeping the plural noun. Ten changed instructions still triggered Tidy. All 61 offline doctests passed and the 85 Linux replay decisions stayed unchanged.

### 2026-12-14: Separate dropped names from invented names

Neon scored `782cd8af` at 68/100. It closed or superseded 73 of 74 prior findings. The capitals list missed invented names and rejected ordinary prose. Its unit exception depended on field text. `voiceiq-c54f-384n.json` recorded 244,855 input and 74,531 output tokens (319,386 total). Weekly quota fell from 58% to 56% and five-hour quota from 93% to 85%.

On main `9c347c56`, the unchanged gate accepted an invented Morgan at the start or middle of a sentence, “Pay the bill” → “Pay Bill”, and an added “with Bill”. All eight cases passed both attempts in an empty or Draft. field. Dropping Priya when the field named her still triggered a retry. The scratch Linux test used an English language stub and an explicit tuple type in SpokenWords for the compiler.

We restored `f820677f`'s checks instead of using capitalization to detect inventions. That work belongs after 0.16.0 with #388's word alignment. The gate now counts May in the field or at a clause start unless it adjoins a day or year. “May sent the deck” → “She sent the deck” now uses Tidy. All 57 offline doctests passed and the 85 Linux decisions stayed unchanged.

### 2026-12-14: Review outage and formatting follow-up

CI and Mac checks passed on `7d661d92`. Both Neon reviews returned HTTP 404 NOT_FOUND without a verdict. `voiceiq-c54f-384o.json` recorded 119,682 input and 1,144 output tokens (120,826 total), weekly 56% → 56%, five-hour 85% → 83%. A model selection probe succeeded but did not establish a cause. `voiceiq-c54f-384p.json` recorded 203,220 input and 18,159 output tokens (221,379 total), weekly 56% → 55%, five-hour 83% → 80%. Neon did not verify the local comparison with main.

Codex found two valid edits that capitalization blocked. Eight assertions reproduced the failures with empty and populated fields. The local follow-up checks the value and currency of “Budget: Twelve dollars.” and recognizes “New paragraph” before counting names. All 59 offline doctests passed. The 85 correction decisions matched `7d661d92`.

### 2026-12-14: Titles, initials and corrected measurements

Neon's slim review of `7d661d92` scored 82/100 with four Medium and three Low findings. `voiceiq-c54f-384q.json` recorded 224,466 input and 76,926 output tokens (301,392 total). Weekly quota went from 55% to 53% and five-hour quota from 80% to 72%. Neon found no increase in accepted invented names compared with main.

The new cases failed 85 assertions on `4787b3a4`. The gate now checks titles against the aligned surname and distinguishes dotted initials from labels, times, and units. It checks a replacement before locking an opener and allows commands to continue a sentence in lowercase. British and US metric spellings accept attached symbols or one space, never a comma or sentence break.

All 64 offline doctests passed. The Linux replay matched all 85 decisions (39 keep, 22 retry, 24 Tidy). Only the two Spanish echo checks failed with the English-only stub, as on main. The short “Check the slides” reply still retries with either “Draft.” or “Option A. Draft.” because it drops most distinct words. Adding “before lunch” to both input and reply keeps the edit in either field.

The Mac mini passed 86 tests, 331 filtered cleanup cases and 64 doctests on `345e0e5a`. No #350 decision or historical output changed. The 158 focused rows included 49 newly accepted edits and 22 newly rejected edits (20 malformed unit gaps and two lost initial periods).

### 2026-12-14: Spoken commands and title retention

Neon had already started reviewing `4787b3a4` before the seven fixes landed on the branch. `voiceiq-c54f-384r.json` scored 74/100, repeated those findings and added two Mediums. It used 196,833 input and 67,090 output tokens (263,923 total). Weekly quota went from 53% to 52% and five-hour quota from 72% to 66%.

The first reproduction failed 57 assertions on `345e0e5a`. Tidy and the writer check now interpret spoken marks before counting names. The gate treats a capital after a colon or semicolon like a sentence opening and still checks converted amounts. “Ask Dr. Priya, I mean Patel” used to lose “Dr.” The resolver now removes only Priya and the cue. A replacement with its own title can still replace both words.

All 69 offline doctests passed. The Linux replay matched all 85 #350 decisions. The only failures were the two known language-stub cases.

The Mac passed 86 tests, 331 filtered cleanup cases and 69 doctests on `4d714a92`. The only historical changes (15/500 outputs) restored “Prof.” in three fields. CI passed.

### 2026-12-14: Compare 384s against main

Neon scored `4d714a92` at 72/100 (one High, four Medium, one Low). `voiceiq-c54f-384s.json` used 248,479 input and 73,441 output tokens (321,920 total). Weekly quota fell from 52% to 50% and five-hour quota from 66% to 60%.

The release owner limited the gate to regressions. I ran the same synthetic inputs against `9c347c56` and the branch in the Linux harness. Main rejected “Owner: Morgan” when the field contained Priya, but the branch accepted it. On main all 20 contradictory replies across ten markers failed both attempts. The branch accepted 17. Main accepted the valid time, label, mark, title and budget edits. It preserved emphatic “full stop” and did not preprocess St. Louis into St. Chicago.

The gate now protects noninitial names independently of punctuation. It checks amounts separately, compares equivalent titles during alignment, and checks retractions before looking for missing names. Tidy still leaves some spoken commands literal, as on main. The PR records those examples for after 0.16.0. No issue was opened.

On the Mac, `a987a751` passed all 119 focused decisions and matched all 85 #350 decisions and 500 historical outputs. One of 86 Swift tests failed. `testWritingOffTidiesInTheChosenStyle` failed again in isolation and passed on `4d714a92`. The gate counted “And” in “And then book the flights” as a name and discarded the formatted list. The follow-up uses the English list formatter's own lead-ins when checking list output. Explicit Dictionary entries still count.

Codex found that the resolver deleted “Priya, I mean” inside dictated quotations. Main preserved both “open quote … close quote” and “quote … unquote”. On `2d3a0aaf` both lost Priya and the gate rejected the intact quotation with or without Priya in the field. The resolver now skips edits inside the spans that Tidy recognizes as quotations. The Linux replay matched all 85 #350 decisions. Only the two Spanish echo assertions failed with the English-only language stub, as on main.
