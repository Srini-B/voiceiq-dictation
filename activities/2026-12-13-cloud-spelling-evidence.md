# Cloud Dictionary corrections on 13 December

Neon scored the dictation review 82. Two Medium findings concerned the Dictionary. The name check treated matching consonants as enough to reject a correction, even across sentences. The writer check had lost the evidence for spellings that the app resolved before the request.

On the Mac mini, `swift test --package-path VoiceIQCore --filter DictionaryTermGuardTests` failed five assertions on b5336c46. The guard returned Stacy instead of Stacey, Neil instead of Anil and Karan instead of Kiran before a new sentence. It also let the writer undo Hanna and Webb. The app and `eval/promptdump` now pass the resolved phrases to the same check.

For the signed check, compare the transcript and insertion with both engines. Check “Ask Stacy” with Stacey listed and “Call Neil” with Anil listed. Keep Karan in “Ask Karan” and Vanya in “Vanya Petrova”. List Hannah and Web, dictate the two spelling notes for Hanna and show “WMIR Webb Dock West” for the station. A transcript that already has the target spelling does not exercise a correction.

## Post-merge review of #379

I merged 4fb5baa4 without confirming quota. Neon had 89% of the weekly allowance left. The release owner queued the review after merge and now requires the green head SHA before merge. The BlueLobster review `voiceiq-c54f-379.json` scored 82/100. It used 153,654 tokens: 108,309 input and 45,345 output, including 42,888 thinking tokens. Cache reads were 372,775. Weekly quota went from 89% to 88%, and five-hour quota from 55% to 51%.

[PR #388](https://github.com/Srini-B/voiceiq-dictation/pull/388) covers the remaining Medium and two Lows. Run `DictionaryTermGuardTests` on 3274e6c3 and the fix. Repeat “to” before the notes for Hanna and “WMIR” before the station. Check that Webb keeps its case and accents and that “Ask Karan’s team” keeps Karan with either apostrophe.

## Repeated words after a second edit

Neon scored #388 at 2a29a451 76/100. Both Lows closed. Two Mediums remained: long spans counted “and” and “we” as evidence for a name, and short spans with the same neighbours hid the resolved spelling. `voiceiq-c54f-388.json` recorded 158,672 tokens (115,318 input, 43,354 output including 40,591 thinking), 488,492 cache reads, weekly quota 84% to 84% and five-hour quota 38% to 34%.

On the Mac mini, 04466a53 failed five assertions in two tests. The writer kept Hannah three times and Web twice. Matching “ask … to” alone gave both John and Hanna as candidates. Aligning the words in order separated the name change from the dropped “Uh” and the valid Neil to Anil correction. We switched resolved spellings to token alignment and kept phonetic checks for ordinary Dictionary substitutions.

## When repeated names are ambiguous

Neon scored 9e899b10 82/100 after all 66 focused tests and CI passed. All seven earlier findings closed. `voiceiq-c54f-388c.json` recorded 151,432 tokens (103,303 input, 48,129 output including 43,925 thinking), 328,387 cache reads, weekly quota 79% to 78% and five-hour quota 18% to 14%.

On the Mac mini, 38ae2575 failed 30 assertions in six tests. Nine of twelve connector cases failed. The “vs.” example needed a trailing “uh” to reproduce, while “/” and “&” failed in both orders with or without it. The guard also lost spelling after filler removal, changed the wrong duplicate, lowercased Hanna and accepted Kiran after a hesitation. Four time phrases left the stacked note unresolved. The release owner chose to keep the writer's words whenever the guard cannot pair the duplicates reliably.

## Reject the answer instead of repairing a name

Neon scored 01405611 82/100 after CI and 72 focused tests passed. Ten earlier findings closed, but edits beside a name and hesitations still caused mistakes. `voiceiq-c54f-388d.json` recorded 168,205 tokens (114,806 input, 53,399 output including 49,313 thinking), 574,188 cache reads, weekly quota 78% to 77% and five-hour quota 14% to 10%.

Cyron chose the tidied transcript over a polished answer with an uncertain name. The guard now checks the entire protected spelling without patching any part of it. The writer can add a possessive when the spelling and its neighbours still match. The normal Dictionary check still runs for unrelated words. On the Mac mini, 36a0a4ec failed 19 assertions in four tests, including all 12 whole-answer rejection cases. The PR records the replay and final checks.

## Keep resolved names after rejection in As spoken

edeaef08 passed 76 Mac checks and CI. Both 01405611 and edeaef08 kept all seven recorded replies from four synthetic prompts. Neon scored edeaef08 84/100 and closed 17 of 18 earlier findings. `voiceiq-c54f-388e.json` recorded 240,046 tokens (173,609 input and 66,437 output), weekly quota 76% to 75% and five-hour quota 100% to 94%.

As spoken used the original notes on rejection even when the writer had received the resolved name. Only writing off should do that. The regression supplies a writer answer without a key or network call and checks both engine paths with a conflicting Hanna → Hannah replacement. The guard also used to strip uppercase and repeated possessive endings. It now strips at most one lowercase possessive.

## December 14: keep clean edits beside a resolved name

Neon scored main `9c347c56` 82/100 before 0.16.0. A removed “uh” beside Hanna triggered the same warning as a changed name. The guard now checks the name’s position relative to the surrounding content and allows sentence capitalization of a lowercase screen spelling. With writing off, a comma-led spelling note can request the same screen evidence as a “with” note.

The Linux Swift harness reproduced eleven failed assertions on main. All 28 DictionaryTermGuard tests passed after the change, including the existing corrupted-name and duplicate controls. The service tests use a stub writer and local screen text.

Codex caught three regressions beside Hanna. The writer could replace “today” with “Patel” on `774acf74`, drop “Patel” on `e417f58c` or substitute “James” for “Jones” on `d14f3bea`. The focused tests reproduced each change. The guard now checks both sides of the name for additions and deletions. A changed capitalized neighbour needs an explicit replacement when no punctuation separates it from the name. Phonetic similarity alone cannot establish identity.

On `b7e6e217`, four compound-name controls showed why the nearest word was insufficient: “van” hid “Meer”. The guard now checks the entire changed span on either side. CodeRabbit also found that the first check rejected Neil → Anil even with an explicit rule. The first and final checks now use the same filtered rules.

Neon scored `9dac5912` 58/100 (137,539 input and 67,898 output tokens, weekly quota 43% to 41%, five-hour quota 91% to 86%). Punctuation hid changed names, and the guard treated surnames such as Oh as fillers. It also accepted “Ask Patel Hanna” after “Ask Patel and John, I mean, Hanna”. Main rejected that merge in the same offline Mac replay. The new checks compare words across commas, filter only heard fillers, and limit the correction to one word and its cue. The Linux harness failed 18 assertions before the fix and passed all 30 guard tests after it.

The Mac service fell back on “3) Webb” and accepted “Ask Hanna Anil’s team.” without warning on both `9c347c56` and `9dac5912`. The isolated guard rejected the curly apostrophe on both. [Issue #400](https://github.com/Srini-B/voiceiq-dictation/issues/400) tracks these results alongside the single-comma correction and “you know” cases. The release owner limited this pass to regressions.

On the Mac mini the new tests failed 24 assertions on `9dac5912` (18 guard, six service). All 104 focused tests passed with patch `4272beca`. The service warned and restored the Patel correction, Webb Oh and Webb van der Meer. It restored “3) Call Hanna Monday.” without a warning. The offline promptdump replay stripped the copied field prefix and returned “Webb's ready.”

## December 14: restrict the exception to one hesitation

Neon scored `27284689` 58/100 (123,412 input and 71,899 output tokens, weekly quota 40% to 38%, five-hour quota 80% to 75%). The broader checks still let the writer merge names across a pause, a correction or an initial. A Dictionary rule could hide a missing comma. The release owner stopped the full version after the second 58.

The cut-back version starts from `9c347c56`. It keeps the Writing Off screen fix and allows one bare hesitation to disappear only if the remaining text matches exactly. Both the service and promptdump use main’s guard again, with no special permission for Dictionary substitutions.

The same three tests failed 13 assertions on main and 16 on `27284689` (14 unsafe replies and two service assertions). Patch `eb0e4b89` passed all 101 focused Mac tests. Like main, it warned and returned “Ask Webb, Anil.” instead of joining the names. The Linux harness passed all 28 guard tests. Offline promptdump rejected the joined names and accepted “Ask Hanna to join.” after “uh” disappeared.
