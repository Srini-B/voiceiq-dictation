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
| `max_accuracy` + `min_turn_silence=1000` (shipped) | 2 of 3 | 0.939 | 0.29 s |
| `max_accuracy` + `min_turn_silence=1600` | 2 of 3 | 0.939 | 0.27 s |
| `max_accuracy` + `min_turn_silence=2400` | 2 of 3 | | |
| `max_accuracy` + `end_of_turn_confidence_threshold=0.8` | 1 of 3 | | |
| `max_accuracy` + `format_turns=false` | 1 of 3 (STT-3.7 still formats) | | |

The cuts come through the confident end-of-turn path (`min_turn_silence`, server default 400 ms), which is why `max_turn_silence` alone did nothing. The fragment left at 1000 ms and above ("All right.") is a turn of its own after a pause of several seconds. Pre-recorded STT-3.7 on just that turn's audio hears "और" (Hindi for "or"); with about 2 s of audio on either side it hears "or uh", but each call takes 4.3–5.5 s, more than the 3 s budget allows when the fragment is the last turn. Not done here.

## What changed

- `RealtimeTranscription` sends `mode=max_accuracy` and `min_turn_silence=1000` when the language is English, and neither for Detect or another streamed language (see the Tamil check below). Key-up still ends the last turn at once (ForceEndpoint).
- `eval/dictation/stt37.py` defaults to `--mode max_accuracy --min-turn-silence 1000` and, as the app, sends them only with `--language en`; `--mode none --min-turn-silence 0` sends neither, as builds before did.
- Four controls (X18–X21) where "All right", "auto" and "R" are meant as words.

## Measured

Dictation audio eval, both through main's writer, interleaved, 2 passes:

| | no mode | max_accuracy |
| --- | --- | --- |
| D1 / D2 / D5 | 100 / 99.7 / 100 | 100 / 99.7 / 100 |
| names, control flips | 94/94, 0 | 94/94, 0 |
| end-to-end p50 / p90 | 2.29 / 2.82 s | 2.39 / 2.81 s |
| STT tail after key-up p50 / p90 | 0.23 / 0.31 s | 0.24 / 0.34 s |

Second audio run, `max_accuracy` alone against `max_accuracy` + `min_turn_silence=1000`, interleaved, through main's writer:

| | max_accuracy | + min_turn_silence=1000 |
| --- | --- | --- |
| D1 / D2 / D5 | 100 / 99.5 / 97.3 | 100 / 99.3 / 97.5 |
| names, control flips | 94/94, 0 | 94/94, 0 |
| STT tail after key-up p50 / p90 | 0.24 / 0.30 s | 0.24 / 0.31 s |
| end-to-end p50 / p90 | 2.72 / 3.77 s | 2.73 / 3.75 s |

The end-to-end p90 above 3 s in this run is the writer gateway's time that evening, the same in both arms; the speech side adds 0.3 s.

Other languages and accents were checked with the same settings (the owner speaks Tamil, Tamil-English and English, never Hindi):
- English with a Tamil, Indian and US accent (acc_01, acc_02, name_01, long_01, ctrl_01, screen_01; `--language en`): the same words with and without the change (word agreement with the script 0.95 both); one comma became a period. STT tail 0.19–0.27 s against 0.15–0.23 s.
- Tamil and Tamil-English (ml_ta to ml_ta_4) with Detect (`--language none`): STT-3.7 Realtime writes them in the wrong script (Korean, Devanagari) or as English sound-alikes with and without the change, a known limit of the realtime model with Detect; in one case (ml_ta_3) the settings gave Devanagari where no mode gave Latin letters, in 3 of 3 runs each way. So the settings go with English only; Detect streams as before (checked: ml_ta_3 back in Latin letters). Choosing Tamil uses Universal-2 after key-up and was never affected. Detect sending Tamil to STT-3.7 Realtime at all is issue #280.

## Tried and dropped

A writer rule that turns a lone "Auto", "All right", "Alright" or "R" between two options or questions into "or". It fixed the synthetic cases (16 of 16) but hurt others: as a long rule with examples, heldout fell to 82.7–83.3 (the writer carried out "Number five should say …" and "Change the twelfth to the fourteenth") and linebreak to 98.1; as one sentence, keep fell to 87.7, heldout to 84.8, and a control flipped ("Is the deck ready? All right, it looks good" became "or") in 6 of 6. The remaining fragment needs a recognizer-side fix.
