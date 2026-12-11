# 2026-12-11: older dictation issues, rechecked on both engines

## Why

cyron asked to recheck older dictation issues now that dictation uses pre-recorded STT-3.7 and on-device Cohere Transcribe 2, and to fix only the ones still present.

## How it was checked

The audio was synthetic gTTS speech in US and Indian English and Tamil. It came from `eval/dictation/prerecorded.py` (the names set and the probe set) plus nine new clips for spelling notes said without commas. Each clip went through three engines:

- pre-recorded STT-3.7 as the app sends it (the `pr-poll` arm);
- Cohere Transcribe 2 and 2 Nano, from the Q8_0 GGUFs the Mac pins (SHA-256 checked), through transcribe.cpp v0.6.0 on the orb's CPU, verbatim, with `en` or no language for Detect.

Each transcript then went through the app's own prompt (`eval/promptdump`, built on Linux), one GPT-6 Luna call through OpenRouter, and the app's reply handling. Each case got one call; no rounds were run and no prompt eval.

## Results

| Item | STT-3.7 | Cohere 2 / 2 Nano | Status |
|---|---|---|---|
| "Thibault Okonkwo", "Fenwick Szabo", "Kalindra Mehta" | The transcript has "Tabor Okonkwo", "Fenwick Sabo" and "Kalyndra"; the writer writes all three right | The transcript has "Tabo Okonkwo" and "Fenwick Sabo"; the writer writes all three right | Gone |
| "New line" | Breaks | Breaks | Gone |
| Spelling-note crash ("Ask Hannah, with two Ns, without the H") | No crash; the checks ran with field text too | No crash | Gone |
| Spelling rejected after the misheard name ("I emailed Smith." then "Smith with a Y.") | Written "Smyth" | Written "Smyth" | Gone |
| "scratch that" after a spelling note | "Ask Jones." | "Ask Jones." | Gone |
| "or" heard as "All right" or "R" | Neither path cuts turns at a pause any more. The controls "All right." and "Is the deck ready? All right, …" keep their words. | Same | Gone by design; the synthetic audio can't reproduce the owner's pause |
| Tamil under Detect (#280) | Tamil script | Japanese kana or English transliteration | STT-3.7 fixed. On device it stays: Cohere has no Tamil (documented limit, docs/ON_DEVICE.md) |
| Dictionary names heard as ordinary words (#232) | "Prague" for Prayag, "Easel" for Ezhil | Prayag right, "Easel" for Ezhil | Remains (closed as a trade-off for 1.0) |
| "WMIR web with two Bs Dock West" | Kept the note in 2 of 4 clips | Kept the note in 4 of 8 clips | **Fixed** here |
| A note said without commas ("Smith with a Y to send", "Sarah with no H and …", "That's John without the H") | Note written out | Note written out | **Fixed** here |

The #232 check also found that the writer turns real names into Dictionary names on both engines: "Karan and Harsh" became "Kiran and Harish", and "Vanya" became "Vaanya". This is the "no control flips" bar of #232 and the scorecard's D1 item. Fixing it needs writer-prompt work and an eval, so it is left to the names work for 1.0.

## What changed

`PromptV1.spellingNotes` finds the notes both speech models write without commas:

- "to" and "and" may follow a note that ends its clause ("Ask Smith with a Y to send the contract").
- After "that's", "it's", "name is", "named" or "called", a note that drops a letter the heard word has counts when the code can work out the spelling ("That's John without the H" is "Jon"; "Her name is Sarah with no H" is "Sara").
- "2B" and "2B's" count as "two Bs".
- A note said mid-phrase counts only when the screen shows the word as the note spells it. `PromptV1.withShownSpellings` then applies it to the transcript before the writer and every check see it ("WMIR web with 2B Dock West" with "WMIR Webb Dock West" on screen becomes "WMIR Webb Dock West").

Given the note as a SPELLING NOTES line instead, the writer kept the note beside the spelling in 4 of 6 calls ("web with 2B's Webb Dock West"). With text in the field, the checks also read the note's words as words the writer lost and asked again. A note that ends its clause still reaches the writer as a line, as before.

## Measured

- With the change, the WMIR clips came out "WMIR Webb Dock West" in 12 of 12 calls with the screen text, and 12 of 12 with text in the field too, with no second ask. One STT-3.7 clip heard "two Bs" as "2 bees", which isn't detected; the writer spelled it from the screen anyway.
- "Smith with a Y to send" and "Sarah with no H and" were right in 12 of 12 calls. The controls ("Go with a Y-shaped bracket", "She finished with two A's and a B", "Start with a B plan") were unchanged.
- None of the 445 transcripts in the committed `eval/**/*.json` files gets a different prompt. Of the 186 probe transcripts from both engines, 9 prompts changed, and all 9 answers improved.
- Not covered: the owner's recent dictations, which the earlier false-positive checks used. Those stay on the Mac.
- Still left: stacked notes without commas ("Ask Hannah with two Ns without the H"), and Nano hearing "Ns" as "ends".

## Verification

- ValidationGateTests and DictionaryTermGuardTests run on Linux against the new PromptV1, with a NaturalLanguage stand-in. All spelling tests pass. The new assertions (3 comma-less notes and 3 screen-applied notes) fail on main. Two Spanish echo-guard tests fail on Linux only, because the stand-in reads every text as English.
- The Mac package tests and builds: see the PR.

## Review

Neon was not called: its quota runs out until 13 Dec 00:38 UTC. The review is deferred under cyron's 2026-12-11 rule (activities/neon-deferred-reviews.md).
