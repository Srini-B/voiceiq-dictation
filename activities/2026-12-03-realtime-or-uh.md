# 2026-12-03: "or" heard as "Auto", "All right" or "R"

## Why

cyron reported that "or" is often written as "all right" or the letter R. His History from 29 Nov to 2 Dec (read on his Mac without changing anything and kept out of the repo) had three such words. Each recording was re-transcribed with pre-recorded STT-3.7 to find which stage made them.

## Finding

The speech model, not the writer. Every case was "or" followed by a hesitation ("or, uh"). STT-3.7 Realtime ended a turn at the pause and wrote the fragment as a sentence of its own: "Auto.", "All right.", "R.". Pre-recorded STT-3.7 heard "or uh" in all three. The writer kept the fragments as heard. Elsewhere in the 121 recordings both models wrote "or" the same number of times (25).

Re-streaming the affected recordings and 20 others to STT-3.7 Realtime:

| Setting | "or" cases fixed | word agreement with pre-recorded (mean ratio, 22 recordings) | last turn after key-up, p90 |
| --- | --- | --- | --- |
| no mode (the app until now) | 0 of 3 | 0.925 | 2.85 s |
| `mode=max_accuracy` | 1 of 3 | 0.937 | 1.41 s |
| `max_turn_silence=2560` | 0 of 3 | 0.936 | 0.28 s |

## What changed

- `RealtimeTranscription` sends `mode=max_accuracy`. Key-up still ends the last turn at once (ForceEndpoint).
- `eval/dictation/stt37.py` defaults to `--mode max_accuracy`, as the app now streams; `--mode none` sends no mode, as builds before did.
- Four controls (X14–X17) where "All right", "auto" and "R" are meant as words.

## Measured

Dictation audio eval, both through main's writer, interleaved, 2 passes:

| | no mode | max_accuracy |
| --- | --- | --- |
| D1 / D2 / D5 | 100 / 99.7 / 100 | 100 / 99.7 / 100 |
| names, control flips | 94/94, 0 | 94/94, 0 |
| end-to-end p50 / p90 | 2.29 / 2.82 s | 2.39 / 2.81 s |
| STT tail after key-up p50 / p90 | 0.23 / 0.31 s | 0.24 / 0.34 s |

## Tried and dropped

A writer rule that turns a lone "Auto", "All right", "Alright" or "R" between two options or questions into "or". It fixed the synthetic cases (16 of 16) but hurt others: as a long rule with examples, heldout fell to 82.7–83.3 (the writer carried out "Number five should say …" and "Change the twelfth to the fourteenth") and linebreak to 98.1; as one sentence, keep fell to 87.7, heldout to 84.8, and a control flipped ("Is the deck ready? All right, it looks good" became "or") in 6 of 6. The remaining two fragments need a recognizer-side fix.
