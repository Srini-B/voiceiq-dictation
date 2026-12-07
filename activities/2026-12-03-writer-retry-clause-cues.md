# 2026-12-03: the field retry asks again only on real corrections (#241)

## Why

#226 added `ValidationGate.writesAgainWithoutField`: when the field's text made the writer change what was said, the app asks the writer once more without the field. Fable's fifth review of #226 found that it also asked again on everyday phrases that contain a correction cue ("Can you delete that helper function", "Don't forget that the review is at three") and on corrections whose cue the list lacked ("Send it to Karthik, sorry, Imran"), where the name check fired on a right answer. The answers stayed right, but each of those calls took about 2 s longer.

## What changed

- The correction cues are a table (`ValidationGate.corrections`), each with where it must stand to take back the clause before it:
  - `firm` ("scratch that", "strike that", "on second thought"): it opens a clause.
  - `alone` ("no wait", "actually no", "never mind", "delete that", "forget that", "start over", "I changed my mind"): a clause of its own; at a sentence start only with more words in the same sentence, so "Did you check? Actually, no." and "Actually, no. I'll check now." take nothing back.
  - `aside` ("wait", "sorry", "I mean", "or rather"): a clause of its own inside a sentence, with more words in that sentence, takes back the clause before; leading into the replacement (", sorry Tuesday") marks it as replaced. At a sentence start or end it is content ("Sorry, I was out.", "…, sorry. I'll join in five.").
  - `lead` ("make that", "no", "actually"): mid-sentence with more words after it, it only marks the clause before as replaced. It never triggers a retry by itself.
- A cue of several words must be said without a clause break inside it: "Actually, no, I haven't" is two clauses, not "actually no".
- A cue marks the clause before as replaced only when the writer left the cue out (fewer times than it was said, and not kept together with the word after it), so a cue kept as content (", no rush") never hides a name the writer dropped. A replaced clause doesn't count for the name check or the "most words gone" check.
- A correction after other cue words (", actually, no, scratch that,") reaches past them to the clause before. Past a cue word that opens a sentence, only "scratch that", "strike that" and the `alone` cues with words after them in their sentence reach into the sentence before ("Ask Raghav. No, scratch that, ask Imran.", "Send it to Priya. Sorry, never mind, send it to Arun."); the others stay in their sentence ("Good catch. So, wait, is that…" and "The tests are green. So, on second thought, …" take nothing back). Changed 2026-12-07 (#282); before, every chained cue but the `firm` ones stopped at the sentence start.
- The tokenizer drops only hesitations (um, uh) and passes their clause start on to the next word. A period or colon counts only before a space, a closing quote or bracket, or the end, and not after a title, so "1.2", "3:30", "Fly.io" and "Dr. Patel" stay in their clause; `--` and a spaced `–` or `-` end one.

## Eval

- 14 synthetic fidelity cases: K16–K21 and K26–K28 (cue words said as content, with field text) and R16–R20 (corrections with `aside` and `lead` cues). `fidelity.py` reports how many calls asked again per set.
- 6 audio cases with field text in `eval/dictation/cases.json` (`field_*`), so the dictation run's end-to-end p90 covers the retry.

## Neon reviews

Gemini 4 Neon scored 8d0306c at 62: cues still counted at a clause end ("Can you delete that?", "There's no wait."), fillers and in-word periods broke clauses, and a cue kept as content could hide a dropped name. Fixed in 8cc1e63: a retracting cue counts only as a clause of its own; fillers are dropped before finding clauses; "1.2", "Fly.io" and "Dr. Patel" stay in their clause and dashes end one; a leading cue marks the clause before only when the writer left it out. At cc204e5 it scored 74 (the tokenizer also dropped "so" and "okay"; `firm` counted at a clause end; chained cues stopped at the first word); fixed in fe04193. At fe04193 it scored 78: a cue at a sentence's end still counted when another sentence followed ("…, sorry. I'll join in five."), "Actually, no, I haven't" matched across the comma, chains crossed into the sentence before and trimmed real words off the clause, and a cue word dropped elsewhere could hide a dropped name. Fixed in ed77b42, each with a case in `testCuesStayInsideTheirSentence` (14 of its checks fail on fe04193). At ed77b42 it scored 86 with one Medium: a sentence-initial cue word ("Ask Raghav. No, scratch that, …") stopped "scratch that" from reaching the sentence before. Fixed after ed77b42: only `firm` cues cross that boundary; a cue kept with its next word counts as kept also before a comma; "ok" chains like "okay".

## Measured

GPT-6 Luna, effort none, 3 Dec. Main is 85a47d6 (the morning run; main's later reruns died on gateway timeouts). Fidelity at ed77b42 (10 rounds); audio, echo, sentence and linebreak at fe04193, whose prompt and gate inputs are the same.

| | main | branch |
| --- | --- | --- |
| fidelity rewrite / keep / heldout | 95.5 / 99.0 / 95.5 | 94.5 / 99.6 / 96.4 |
| fidelity continuation / dictionary / control | 99.3 / 75.0 / 100 | 100 / 72.5 / 100 |
| asked again, rewrite / keep / continuation | 61 / 50 / 29 | 10 / 0 / 27 |
| fidelity writer p90 | 5.25 s | 2.38 s |
| audio run D1, names, flips | 100, 94/94, 0 | 100, 94/94, 0 |
| audio run end-to-end p90 | 3.94–3.98 s | 2.97 s |

Echo 0/99 inserted, sentence 149/150 continues and 45/90 new sentence, linebreak 99.3 (0 wrong breaks).

R17 ("I can do Monday, sorry, Tuesday" loses "I can do") misses 8/10 here and 9/10 on main: the writer drops the frame with or without a retry. The dictionary set's D1 misses (2/10) come from calls that never ask again, with main's prompt.
