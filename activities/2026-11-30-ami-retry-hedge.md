# 2026-11-30: AMI retry and hedge rules (#224)

## Why

At the 0.9.0 cut (2e717871), six notes-only AMI ES2004a runs scored 89.7 against the 90.0 floor (89, 90, 90, 89, 89, 91). The judge's cost drivers:

- In 6 of 6 runs the first draft dropped the group step, and the no-action retry wrote it back vaguely ("Do individual work before reconvening") or with an extra "reconvene" or "liaise" action in 4 of 6.
- In 4 of 6 runs, "in the first year" was stated as fact, although the only answer to that question was a guess.
- In 3 of 6 runs, Sarah was credited with a question another speaker asked.

## Change

- `MeetingNotesPrompt.missingActions`: when a quoted line is a group line, the retry adds five sentences. The group step's text says the work when the meeting said it anywhere, otherwise it keeps the speaker's words, and it never invents the work. Agreeing to meet again adds no action. Arranging that meeting, getting back to someone, and work to finish before it are still actions. The next meeting is a deadline only for a task its speaker tied to it. A remark that commits nobody adds no action. A retry that quotes only "I'll" lines is unchanged.
- The certainty rule: a detail confirmed only by a guessed answer stays a guess unless someone plainly confirms it, then or later. The rest of the statement stays as said, and a hedged yes to a request is still an action.
- `MeetingsEval`: `EVAL_FORCE_RETRY=1` appends the retry to the first request, so the retry text can be tested on meetings whose first drafts never trigger it.
- Attribution wording is unchanged.

## How it was run

- Notes-only runs on the baseline transcripts (`EVAL_TRANSCRIPTS`), on the Mac mini through `scripts/mac-queue.sh`, with gpt-6-luna through AssemblyAI's LLM Gateway. No Gemini.
- Judge: Claude Fable 5.2 in the judge thread (T-01a216f5).
- Code review: Fable 5.2 in a separate review thread.

## Results

| Head | Set | Scores | Mean | Bar |
|---|---|---|---|---|
| 825e4d9e | AMI ES2004a | 89, 91, 90, 91, 90, 88 | 89.8 | 90.0: fail |
| 825e4d9e | s3 / s3-echo | 94, 94, 94 / 95, 94, 94 | 94.0 / 94.3 | 93.5 / 93.8: pass |
| 825e4d9e | ES2008a, unseen, one transcript | main 90, 89 / branch 91, 89 | 89.5 / 90.0 | no harm: pass |
| 52e87bb7 | AMI ES2004a, blind, one sitting with the cut's six | cut 88, 89, 89, 88, 89, 91 / branch 88, 90, 90, 90, 88, 91 | 89.0 / 89.5 | no measurable change |
| 52e87bb7 | ES2008a, forced retry | 90 | | no harm |
| 52e87bb7 | h1 / h2, hand-written, forced retry | pass / pass | | |

- s3 and s3-echo carry over from 825e4d9e to 52e87bb7. Neither receives the retry, and the certainty rule did not change between the two heads.
- 37f5e3e7 added "what someone will only do at the meeting itself is not an action". Review found that it contradicted the base rule ("I'll demo X at the sync" is a commitment), so it was removed before any of its runs were judged.
- The blind sitting: the judge recognised the cut's six packets from earlier, and scored them 0.7 lower than at the cut. Compare the two sets only within that sitting. With a run-to-run standard deviation near 1.2, a measurable difference between two six-run means needs about 1.4 points. +0.5 is not one.

Fault counts from the blind sitting (cut / 52e87bb7):

| Fault | Cut | 52e87bb7 |
|---|---|---|
| "first year" stated as fact | 4 of 6 | 1 of 6 |
| reconvene or liaise action | 3 of 6 | 0 of 6 |
| line credited to Sarah that another speaker said | 3 of 6 | 1 of 6, plus half of one |
| vague group step | 2 of 6 | 2 of 6 |
| no group step | 0 of 6 | 1 of 6 |
| non-task action | 0 of 6 | 1 of 6 |
| brainstorm type | 1 of 6 | 1 of 6 |

Reading: no worse, and the faults moved. The faults the change targets fell: guessed facts, reconvene actions and, unexpectedly, wrong credits. In one run (52e87bb7 run 1), the first draft's only action was "Buy a remote control currently on the market". Because that draft had an action, the retry never fired, and the group step was lost. The retry cannot fix a first draft that has some action but not the group step.

## Outcome

The six-run AMI mean is under the 90.0 bar at every head the judge scored, so the gate is not met. Under review advice (M2 on #224), 52e87bb7 is the last wording for this PR. Whether a "no worse, faults moved" result merges for 0.9.0 is the release owner's call. The next prompt change should make the first draft keep the group step, rather than relying on the retry.
