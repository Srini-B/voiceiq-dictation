# 2026-12-03: the field retry asks again only on real corrections (#241)

## Why

#226 added `ValidationGate.writesAgainWithoutField`: when the field's text made the writer change what was said, the app asks the writer once more without the field. Fable's fifth review of #226 found that it also asked again on everyday phrases that contain a correction cue ("Can you delete that helper function", "Don't forget that the review is at three") and on corrections whose cue the list lacked ("Send it to Karthik, sorry, Imran"), where the name check fired on a right answer. The answers stayed right, but each of those calls took about 2 s longer.

## What changed

- The correction cues are a table (`ValidationGate.corrections`), each with where it must stand to take back the clause before it:
  - `firm` ("scratch that", "on second thought", "no wait"): it opens a clause or one follows it.
  - `alone` ("never mind", "delete that", "forget that", "start over"): a clause boundary or the end follows it.
  - `aside` ("wait", "sorry", "I mean", "or rather"): its own clause inside a sentence (", wait,") takes back the clause before; opening a clause only marks that clause as replaced.
  - `lead` ("make that", "no", "actually"): opening a clause inside a sentence only marks the clause before as replaced. It never triggers a retry by itself.
- A clause marked as replaced no longer counts for the name check or the "most words gone" check, so "Send it to Karthik, sorry, Imran" written as "Send it to Imran" isn't asked for again.
- "Ask Raghav, wait, ask Imran…" written word for word is now asked for again (an `aside` cue).

## Eval

- 11 synthetic fidelity cases: K16–K21 (cue words said as content, with field text) and R16–R20 (corrections with `aside` and `lead` cues). `fidelity.py` reports how many calls asked again per set.
- 6 audio cases with field text in `eval/dictation/cases.json` (`field_*`), so the dictation run's end-to-end p90 covers the retry.

## Neon review

Gemini 4 Neon scored 8d0306c at 62: cues still counted at a clause end ("Can you delete that?", "There's no wait."), fillers and in-word periods broke clauses, and a cue kept as content could hide a dropped name. Fixed in 8cc1e63: a retracting cue counts only as a clause of its own; fillers are dropped before finding clauses; "1.2", "Fly.io" and "Dr. Patel" stay in their clause and dashes end one; a leading cue marks the clause before only when the writer left it out.

## Measured

At 8cc1e63, GPT-6 Luna, effort none, 3 Dec. Main is 85a47d6.

| | main | branch |
| --- | --- | --- |
| fidelity rewrite / keep / heldout | 95.5 / 99.0 / 95.5 | 94.0 / 99.2 / 96.4 |
| fidelity continuation / dictionary / control | 99.3 / 75.0 / 100 | 98.7 / 72.5 / 100 |
| asked again, rewrite / keep / continuation | 61 / 50 / 29 | 11 / 0 / 25 |
| fidelity writer p90 | 5.25 s | 2.51 s |
| audio run D1 / D2 / D5, names, flips | 100 / 99.2 / 95.6, 94/94, 0 | 100 / 99.4 / 100, 94/94, 0 |
| audio run end-to-end p50 / p90 | 2.35 / 3.94 s | 2.29 / 2.83 s |

Echo 0/99 inserted, sentence 149/150 continues and 43/90 new sentence, linebreak 99.3 (0 wrong breaks).

R17 ("I can do Monday, sorry, Tuesday" loses "I can do") misses 8/10 here and 9/10 on main: the writer drops the frame with or without a retry. The dictionary set's D1 misses (2/10) come from calls that never ask again, with main's prompt.
