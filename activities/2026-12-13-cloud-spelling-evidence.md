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
