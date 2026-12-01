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

## Release gate against 0.8.0 (same evening)

The release owner set the rule before any result came in. In one blind sitting, six fresh notes-only AMI ES2004a runs on v0.8.0 (91c563e2) are scored alongside six on 52e87bb7, with run N on the same baseline transcript for both. The gate passes if the 52e87bb7 mean is at least the v0.8.0 mean minus 0.5 and no fault class is worse than on v0.8.0.

| Build | Scores (runs 1 to 6) | Mean | Mean of 92 minus unrounded deductions |
|---|---|---|---|
| v0.8.0 | 90, 89, 88, 89, 91, 90 | 89.5 | 89.75 |
| 52e87bb7 | 90, 92, 91, 90, 87, 89 | 89.8 | 89.92 |

Each score is 92 minus the run's deductions, rounded down to a whole point. The last column averages the deductions before that rounding, so it is higher than the mean of the scores.

| Fault (runs out of 6) | v0.8.0 | 52e87bb7 |
|---|---|---|
| "first year" stated as fact | 1 | 0 |
| vague group step | 3 | 2 |
| no group step | 0 | 1 |
| non-task action | 0 | 1 (two in that run) |
| reconvene or liaise action | 2 | 0 |
| wrong credit to Sarah | 1 | 1 |
| brainstorm type | 1 | 1 |
| duplicated facts | 1 | 1 |
| group step without an "Everyone" owner (not on the ledger) | 6 | 0 |

- The mean test passes: 89.8 against a threshold of 89.0.
- Two fault classes are worse, and both come from one run, 52e87bb7 run 5. That run made one notes call: its first draft listed "Buy a remote control currently on the market for comparison" and "Give another PowerPoint presentation" as actions. Because the draft already had actions, the retry never fired, and the group step was lost. This is the gap 0.10.0 must close.
- The retry fired in 5 of the 6 52e87bb7 runs and in none of the v0.8.0 runs.

## Release decision

The release owner applied the rule as written: "no fault class worse" fails on non-task action (0 to 1), so 0.9.0 did not ship on 2026-11-30. All macOS CI jobs were queued from about 16:49 UTC because of a runner shortage, which would have stopped the release anyway. #224 still merges once CI is green, because it beats main as main stands.

## Next (now the 0.9.0 prerequisite)

A new PR on top of #224 has to make the first draft keep a specific group step and never write a non-task action. The target failure is 52e87bb7 run 5: its first draft's only actions were "Buy a remote control currently on the market for comparison" and "Give another PowerPoint presentation", so the retry never fired. The retry can't recover a first draft that has some action but not the group step.

Gate for that PR, set by the release owner before any result. It is a new test, not a re-score of the numbers above:

- One blind sitting with 6 notes-only AMI ES2004a runs on v0.8.0 and 6 on the new head, interleaved and unlabelled, with run N on the same baseline transcript for both builds.
- The new head's mean must be at least v0.8.0's mean minus 0.5.
- A fault class counts as worse only if it appears in at least 2 more runs than on v0.8.0, since one run in six is within the measured run-to-run spread.
- s3 and s3-echo keep their 0.5 tolerance (94.0 and 94.3).
- ES2008a must not drop.

## #227 release sitting (first-draft group lines, 3524fe47)

#227, which is stacked on #224, quoted the transcript's group lines to the first draft and added an action check. It was tested under the rule above in one blind sitting. Six fresh notes-only ES2004a runs were made on v0.8.0 and six on 3524fe47, with run N using the same transcript on both. The judge was Fable 5.2, working from the fixed ledger.

| | v0.8.0 | 3524fe47 |
|---|---|---|
| Scores | 89, 90, 90, 90, 89, 88 | 88, 90, 87, 90, 91, 89 |
| Mean | 89.33 | 89.17 (bar 88.83: pass) |

| Fault (runs out of 6) | v0.8.0 | 3524fe47 |
|---|---|---|
| "first year" stated as fact | 3 | 0 |
| wrong credit to Sarah | 3 | 1 |
| vague group step | 1 | 2 |
| no group step | 0 | 1 |
| non-task action | 2 | 3 |
| brainstorm type | 1 | 3 |
| group step owned by "Everyone" (not charged) | 0 | 5 |

- Brainstorm type rose by two runs, so the gate failed. The release owner kept it as a fault class, so 0.9.0 did not ship on 2026-11-30.
- Other checks:
  - s3 scored 94.3 and s3-echo 95.0.
  - s4 scored 94 and 94, with no "Everyone" action.
  - ES2008a scored 89 and 89 on main against 89 and 90 on 3524fe47, so there was no drop.
  - The hand-written h3 passed every item except an owner the transcript never names.
- The main goal was not met. The retry still fired in 5 of 6 runs at 3524fe47, so the first draft still dropped the group step. In the run where the retry did not fire, the only action was "Give another PowerPoint presentation", and the group step was lost.
- #227 stays a draft for 0.10.0.

## Next

The release owner's direction for the next window is to stop relying on prompt wording for the group step and change the structure instead. That means running an action check on every draft ("does the list carry the group step, and is every item a task?"), not retrying only when the list is empty. This is a hypothesis to test against the same blind v0.8.0 rule, not a settled design.

## 2026-12-01: main against v0.8.0, and the revert

The release owner set this rule the day before: one blind sitting with 6 fresh notes-only AMI ES2004a runs on v0.8.0 (91c563e2) and 6 on main (98a2aa24, which carries #224's wording). Run N used the same transcript on both builds. Main passes if its mean is at least v0.8.0's minus 0.5 and no fault class is worse by 2 or more runs. On ES2008a, 2 runs per build, main must not be lower. Judge: Fable 5.2, fixed ledger.

| | v0.8.0 | main |
|---|---|---|
| ES2004a scores (runs 1 to 6) | 91, 90, 89, 90, 90, 90 | 91, 86, 91, 91, 91, 89 |
| Mean | 90.00 | 89.83 (bar 89.50: pass) |
| ES2008a | 89, 90 (89.5) | 90, 91 (90.5): pass |

| Fault (runs out of 6) | v0.8.0 | main |
|---|---|---|
| "first year" stated as fact | 1 | 0 |
| vague group step | 2 | 0 |
| no group step | 0 | 1 |
| non-task action | 0 | 2 |
| reconvene or liaise action | 1 | 0 |
| wrong credit to Sarah | 0 | 1 |
| brainstorm type | 1 | 2 |
| duplicated facts | 2 | 1 |

Non-task action is worse by two runs ("Give another PowerPoint presentation" in main run 2, whose first draft had only that action, so the retry never fired; "Buy one of the remote controls" in main run 4), so main fails. As decided in advance, `MeetingNotesPrompt.swift`, its test file and the planning type's Risks description are restored to v0.8.0's, which passes the relative gate by definition. The structural fix (check every draft's action list, not only an empty one) is 0.10.0 work.
