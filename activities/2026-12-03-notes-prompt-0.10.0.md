# 2026-12-03: Notes prompt for 0.10.0 (#251)

## Why

0.9.0 shipped v0.8.0's notes prompt (#233) because every head from #210 to #224 lost ES2004a's group step in the first draft. The no-action retry then fired in 5 or 6 of 6 runs and wrote vague or "reconvene" actions. #210 rewrote the actions bullet, and v0.8.0's version carried a near-copy example ("we'll all go off and do our parts").

#251 keeps v0.8.0's actions bullet, deadline rule and retry text unchanged. It restores only the rules that measured as gains:

- a price, cost, budget or target that was only stated is not a risk;
- credit goes to the person whose own line raised a point;
- a guessed answer stays a guess;
- a final check for Risks.

It adds one new rule: a person asked to do a task by name owns that task.

## Review

Gemini 4 Neon reviewed the PR with agy on BlueLobster. The first pass scored 86 (one Medium). efc455f2 scored 95 with no High or Medium. The one remaining Low (rulebook wording) is fixed in 08a92fc5, which changes docs only.

## Gate sitting (blind, Neon, one agy task)

Runs are notes-only MeetingsEval runs from the baseline transcripts on the Mac mini, efc455f2 against v0.8.0 (91c563e2). Run N uses the same transcript for both builds. Neon scored A01–A12 and B01–B04 blind, using the fixed ledger (start at 92, subtract deductions, round up).

| Part | v0.8.0 | #251 head |
|---|---|---|
| AMI ES2004a, 6 runs | 88, 92, 89, 90, 91, 91 (mean 90.17) | 91, 91, 90, 91, 90, 92 (mean 90.83) |
| AMI ES2008a, 2 runs | 85, 89 (87.0) | 92, 91 (91.5) |
| No-action retry fired (ES2004a) | 1 of 6 | 0 of 6 |

Fault classes, in runs out of 6 (v0.8.0 → head):
- vague group step: 3 → 2
- non-task action: 0 → 1 (run 5: buy a remote, another PowerPoint)
- reconvene/liaise: 1 → 0
- wrong credit to Sarah: 2 → 0
- brainstorm type: 2 → 0
- duplicated facts: 1 → 0
- "first year" stated as fact: 0 → 0
- no group step: 0 → 0

No class is worse by 2 or more runs.

On the head only, s3 scored 96, 95, 92 (94.33) and s3-echo scored 89, 98, 92 (93.00). s3echo-1 leaves out Grace's 4.2 rating. s3-3 and s3echo-3 write Alex's deadline as "then"; that is the pointed-back deadline case, whose rule stays reverted as in v0.8.0.

Smoke meeting (office move): "Book the movers" still has no owner on either build. Daniel answers with his own "I'll book the movers", which ties the task to his unnamed voice. Only speaker naming (#255) fixes that case. The asked-by-name rule covers the case where the person asked doesn't answer with "I'll".

## Rule change: s3 and s3-echo bars are relative (release owner, 2026-12-03)

The s3 and s3-echo bars (within 0.5 of 94.0 and 94.3) were absolute scores from Fable 5.2. The judge is now Neon, so those numbers don't transfer, for the same reason AMI moved to a relative bar. The rule was set before any result of the follow-up sitting existed. From now on, s3 and s3-echo in every gate are scored against v0.8.0 in the same blind sitting: pass needs the head's mean ≥ v0.8.0's mean − 0.5.

For #251: s3-echo ×3 on v0.8.0 and ×3 on the head (same transcript per N), in one blind Neon sitting. If it fails, the pointed-back deadline rule comes back and the PR is re-gated.

Result: pending.
