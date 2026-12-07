# 2026-12-07: dictation's writer works from pre-recorded STT-3.7

## Why

cyron, 4 Dec: "AssemblyAI is fast but its realtime misses many formatting
issues and some incorrect transcriptions, due to this writer gets it wrong
too… Then switch to non live even if it take some more time. I'll validate
it on real use." A longer wait than the old 3 s target is accepted, and the
cost target stays under ₹400 a month.

## What changed

- At key-up the recording goes to pre-recorded STT-3.7 (Universal-2 for its
  languages), and the writer (GPT-6 Luna) gets that transcript. The
  STT-3.7 Realtime stream stays only for the draft the field shows while the
  text is written. It also stands in when the recording can't be transcribed
  within 15 s plus a quarter of the audio
  (`AssemblyAITranscriptionService.heard`).
- Detect no longer streams. The recording's language detection sends Tamil
  to Universal-2 (#280).
- A dictation's upload, job and polls share one connection, warmed at
  key-down, and its polls start at 250 ms.
- Spoken spelling, rechecked on the new path's transcripts (below) and
  fixed: Neon's High and two Mediums on 0.11.0, the "uh" and "dropped
  spelled name" Lows, #291's four Lows, and the cut-off mark pre-recorded
  STT-3.7 writes ("Smith- with a Y").

## Measurements (eval/dictation/prerecorded.py, synthetic gTTS audio)

The audio was gTTS speech in Indian, US, UK, Australian, South African,
Irish, Canadian and Nigerian English, plus Tamil. Calls ran from the orb in
Chennai, with a warm connection and the app's poll schedule.

| Arm (run1, 59 clips) | Names exact | Controls kept | WER (en) | Key-up to transcript p50 / p90 |
| --- | --- | --- | --- | --- |
| Pre-recorded STT-3.7 | 75.2 | 88.5 (3 of 26 lost) | 4.26% | 3.29 / 4.15 s |
| + Dictionary as keyterms | 92.1 | 57.7 (11 of 26 lost) | 2.87% | 4.08 / 4.83 s |
| STT-3.7 Realtime (before) | 70.3 | 88.5 | 4.80% | 0.23 / 0.33 s (last turn) |

- **Keyterms stay off.** They turn real names into Dictionary names (Karen→Karan,
  Aaron→Arun, Rowan→Rohan, Warren→Varun), which the writer can't undo. The
  old D1 rule takes 10 points per changed control, which puts the keyterms
  arm far below. On the #232 set (probe1), keyterms recovered Prayag, Ezhil,
  Brindha, Arivu, Kavyasri and Thangam, but lost Karen, Cora and Vanya. #232
  stays open.
- **The 0.11.0 misheard names** ("Tebo Aconquo", "Fenwick's abo", "Kalindra"
  without "Mehta"): pre-recorded STT-3.7 heard "Tabor Okonkwo", "Fenwick
  Sabo" and "Kalyndra Mehta". GPT-6 Luna, with them in the Dictionary, wrote
  all three correctly (one OpenRouter call each).
- **"New line"**: the writer now breaks the text, as "\n\n" rather than "\n".
  This was passed to the writer-rules thread.
- **Tamil**: under Detect and under Tamil, pre-recorded STT-3.7 with
  Universal-2 returned Tamil script. The stream wrote Devanagari.
- **"All right."**: it was a Realtime turn of its own after a pause.
  Pre-recorded STT-3.7 heard "or uh" on the owner's three recordings
  (2026-12-03-realtime-or-uh.md). The synthetic pause didn't reproduce it.

## Cost per dictation (list prices, ₹93 to the dollar)

For a 20-second dictation:

| Item | Cost |
| --- | --- |
| Pre-recorded STT-3.7 ($0.21/h) | ₹0.11 |
| Realtime stream for the draft ($0.30/h) | ₹0.16 |
| GPT-6 Luna (about 8,000 prompt tokens) | ₹0.08 |
| **Total** | **about ₹0.35** |

At the owner's 160 dictations a month that is about ₹56. With 4 meeting
hours (₹112) the month is about ₹170, under ₹400. The typical profile, 600
dictations and 10 meeting hours, comes to about ₹490.

## Verification

- ValidationGateTests (all of them) were run on Linux against the new
  PromptV1 and ValidationGate. They pass, and the new assertions crash or
  fail on main.
- The package tests and builds ran on the Mac mini (see the PR).

## Review

Neon (gemini-4-neon-high, one pass, plan mode) reviewed 74b91ee8 and scored it 93/100. It closed every earlier finding (0.11.0's H1, M1, M2, L1 and L3, and #291's four Lows) and found no new High or Medium. Cost: 166k input, 45k output and 42k thinking tokens. gemini-weekly went from 0.936 to 0.925, and gemini-5h from 0.806 to 0.762. All five of its new Lows are fixed in the next commit:

- The comma before a cue now stays after a hesitation or a chained word ("uh wait", "ok, scratch that").
- Two notes merge only within a line.
- STT's cut-off mark ("Hannah- without the H") sets the word apart like a comma.
- A dropped opening name is checked against the field's spelled form.
- `heard` races the stream against the recording: a recording that finishes first goes to the writer at once, with no draft, and the stand-in limit counts from key-up.

CI on 74b91ee failed only on a Swift 6 Sendable error in the new test file; that is fixed too.

## 0.12.0 pre-release review fixes

Neon reviewed v0.11.0..cd87e64f and scored it 84. All four findings it raised are fixed:

- **Medium:** Esc while `heard` waited for the stream to stand in for a failed recording was not passed on. The wait ran up to 4 s, and the cancelled draft could still appear. The wait now cancels with its task and shows no draft.
- **Low:** URLError `.cancelled` became `.network("-999")`; it is now a `CancellationError`.
- **Low (0.11.0 L2):** the 8-note cap applies only to the prompt's section. The checks see every note.
- **Low (0.11.0 L5):** a Dictionary rule whose wrong form is a word spelled out in this dictation is skipped, so "Smith, with a Y" stays "Smyth".

The new Esc test fails all three of its checks on cd87e64f, and the nine-note test fails there too.

Neon re-reviewed PR #308 (face3464) and scored it 94/100. All four earlier findings are closed. Cost: 100k input and 24k output tokens; gemini-weekly 0.874 → 0.868. Its two new Lows are fixed too. A Dictionary rule now also spares a word that was already heard spelled, or whose spelling the writer works out ("Smyth, with a Y", "kiran, with a lowercase k"). It also spares the possessive's base word ("Smith's, with a Y").

Neon's 0.12.0 delta review found one more Low in that filter. When the code can't work a spelling out ("Chris, with a K"), the writer does ("Kris"), and an auto-learned rule Kris → Chris turned it back. Now a rule is also skipped when its right-hand word is a word spelled out that only the writer works out, possessives included. The filter is `AssemblyAITranscriptionService.rules(_:sparing:)`, with tests for each case, and the URLError mapping is `AssemblyAIClient.error(for:)`, with a test that a cancelled request is a cancel. On Linux, the new filter test fails four cases on the old filter and passes on the new one.

Neon reviewed PR #310 (5b25a672) and scored it 96/100: the Kris → Chris Low is closed. Cost: 61k input and 20k output tokens; gemini-weekly 0.796 → 0.791. Its one new Low is fixed too: a possessive rule (Kris's → Chris's, Smyth's → Smith's) now matches a note on the base word or with the other apostrophe, because both the notes and the rules' sides are reduced to their base word. The new cases fail on 5b25a672's filter and pass now.

The 0.12.0 release check found the realtime stream logging the error "realtime: no Termination within 4.0s" at the moment of a cancel. The stream's `finish` waits with a timer task that ends early when its task is cancelled, and `cancel()` (Esc, or the coordinator dropping the stream after the dictation) ends the wait too; both then read as a timeout. The same log came whenever the recording's transcript won and `heard` cancelled the stream. Now `finish` throws CancellationError without logging when the stream was cancelled or its task was, and keeps the timeout error for a real missing Termination. There is no committed test: the stream's URL is fixed to AssemblyAI's endpoint, and the only observable difference is the log line.

Neon reviewed PR #316 (b366060d) and scored it 94/100 with no High or Medium. Cost: 33k input and 16k output tokens; gemini-weekly 0.734 → 0.731. Its one Low is fixed: `finish` now returns at once with CancellationError when the stream or its task is already cancelled on entry, instead of sending the tail, ForceEndpoint and Terminate and starting the wait.
