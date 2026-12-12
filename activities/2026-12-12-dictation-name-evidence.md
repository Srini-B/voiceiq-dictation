# 2026-12-12: Names and spelling notes after #351

The same English audio can support two readings. “The Prague team” can name the office in Prague. The Dictionary alone cannot establish that the speaker meant Prayag. We kept Dictionary keyterms off and did not change the writer's instructions or run paid prompt evals.

## Speech checks

Six synthetic Indian English clips went through `eval/dictation/prerecorded.py` with `language_code=en`, no keyterms and `fast=True`. All six returned `assemblyai-stt-3-7`.

The Mac mini ran the same clips through `OnDeviceEval` with the pinned Cohere Transcribe 2 Q8_0 model, transcribe.cpp v0.6.0, Metal, English, verbatim.

| Spoken | AssemblyAI | Cohere 2 |
|---|---|---|
| The Prayag team | The Prague team | The Prayag team |
| Hi Ezhil, the Sentrix pilot | Hi Easel, the Centrix pilot | Hi Easel, the Centrix pilot |
| Karan and Harsh will meet Kieran and Aaron | Karan and Harsh will meet Kieran and Aryan | Karan and Harsh will meet Kieran and Aaron |
| Vanya Petrova | Vanya Petrova | Vanya Patrover |
| Ask Hannah with two Ns without the H | Ask Hannah with two N's without the H | Ask Hannah with two ends without the H |
| WMIR web with two Bs Dock West | WMIR Web with 2 Bs doc west | WMIR Web with two B's Doc West |

The name swaps in #351 happened after speech recognition. The tests replay the writer's substitutions against the transcript. They do not infer the original audio from a different name such as Aryan.

Both engines separated the station name this time. The joined regression uses the reported text. The screen must supply the whole phrase in one place, with no competing match. Cohere's “two ends” needs both a double N in the name and a second note that names a letter in it. “Without the age” remains prose.

## 0.14.2 follow-up: Hanna and Dock West

The [release owner's writer check](https://ampcode.com/threads/T-01a268bb-0345-7347-9bff-864dde009559) found two failures after #355. Luna returned Anna in all five stacked-note cases. It wrote Doc West on the first Cohere replay and Dock West on a retry.

VoiceiQ now applies stacked notes it can resolve before the writer sees them. After a first note confirms the spelling, “without the H” removes the final h after a vowel and keeps the initial H. The Dictionary replacement pass reads the original notes so it can spare Hanna. For the station, the same four-word screen match now covers both speech engines' separate words. A conflicting screen match leaves Doc West alone.

On the Mac mini, all seven new assertions failed on cb6d8c79. With the fix, all eight focused tests passed. The seven inputs produced four distinct prompts. One OpenRouter call per prompt to `openai/gpt-6-luna` cost $0.00309 total. Replaying those replies in `promptdump` gave these insertions on the first try:

| Transcript variant | Insertion |
|---|---|
| N's, ends, Ns | Ask Hanna |
| Commas and “please” | Ask Hanna, please. |
| Continued clause | Ask Hanna to join. |
| Doc West and doc west, with the station on screen | WMIR Webb Dock West |

For the release check, dictate “Ask Hannah with two Ns without the H to join” with screen context off. Expect “Ask Hanna to join.” Then show “WMIR Webb Dock West” and dictate “WMIR Web with two Bs Doc West”. Check both the name and Dock in the insertion. Repeat with a different station on screen to check that VoiceiQ does not copy its ending.

## 0.15.0 check without gateway credit

The signed check on f5df17ed exposed three failures when the writer could not run. The sound-alike lookup folded Vanya and Vaanya together. Cohere's “two ends” had become “2 ends” before spelling detection. STT-3.7 put commas inside the station name and sometimes wrote “dot west” or “.west”. Writing Off and a missing key also bypassed spelling detection entirely.

`OnDeviceDictationTests.testTidy` replays those transcripts without a writer call. The station needs one matching screen phrase. We leave “wmiweb” and “Wed” unresolved because the first loses an initial and the second has no B to double. A competing “Dot West” rules out guessing “Dock West”.

Check the field and History separately. In one cloud take History had “Hanna” while the field retained the draft. `TranscriptionResult.inserted` adds only the line prefix to the saved cleaned text. The draft swap needs a separate field check.

On the Mac mini, three tests failed ten assertions on both 37317bfa and 8b6fe477. They produced “Vaanya”, “Ask Hannah with 2 ends without the H to join.” and six station variants with the note still present. All 62 focused tests passed after the fix. [PR #372](https://github.com/Srini-B/voiceiq-dictation/pull/372) also covers a conflicting Dictionary. The spelling pass returns the matched phrase so neither a sound-alike entry for “Web” nor a replacement for “Dock” can undo it.
