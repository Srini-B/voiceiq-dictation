# 2026-12-03: Notes prompt for 0.10.0 (#251)

## Why

0.9.0 shipped v0.8.0's notes prompt (#233) because every head from #210 to #224 lost ES2004a's group step in the first draft. The no-action retry then fired in 5 or 6 of 6 runs and wrote vague or "reconvene" actions. #210 rewrote the actions bullet, and v0.8.0's version carried a near-copy example ("we'll all go off and do our parts").

At efc455f2, #251 kept v0.8.0's actions bullet, deadline rule and retry text unchanged, and restored only the rules that had measured as gains:

- a price, cost, budget or target that was only stated is not a risk;
- credit goes to the person whose own line raised a point;
- a guessed answer stays a guess;
- a final check for Risks.

It added one new rule: a person asked to do a task by name owns that task. After the s3-echo sitting below, 08757ec1 also restored the pointed-back deadline rule.

## Review

Gemini 4 Neon reviewed the PR with agy on BlueLobster. The first pass scored 86 (one Medium). efc455f2 scored 95 with no High or Medium. The one remaining Low (rulebook wording) is fixed in 08a92fc5, which changes docs only.

## Gate sitting (blind, Neon, one agy task)

Runs are notes-only MeetingsEval runs from the baseline transcripts on the Mac mini, efc455f2 against v0.8.0 (91c563e2). Run N uses the same transcript for both builds. Neon scored A01–A12 and B01–B04 blind, using the fixed ledger (start at 92, subtract deductions, round up).

| Part | v0.8.0 | #251 at efc455f2 |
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

On the head only, s3 scored 96, 95, 92 (94.33) and s3-echo scored 89, 98, 92 (93.00). s3echo-1 leaves out Grace's 4.2 rating. s3-3 and s3echo-3 write Alex's deadline as "then"; that is the pointed-back deadline case, whose rule was still reverted at efc455f2, as in v0.8.0.

Smoke meeting (office move): "Book the movers" still has no owner on either build. Daniel answers with his own "I'll book the movers", which ties the task to his unnamed voice. Only speaker naming (#255) fixes that case. The asked-by-name rule covers the case where the person asked doesn't answer with "I'll".

## Rule change: s3 and s3-echo bars are relative (release owner, 2026-12-03)

The s3 and s3-echo bars (within 0.5 of 94.0 and 94.3) were absolute scores from Fable 5.2. The judge is now Neon, so those numbers don't transfer, for the same reason AMI moved to a relative bar. The rule was set before any result of the follow-up sitting existed. From now on, s3 and s3-echo in every gate are scored against v0.8.0 in the same blind sitting: pass needs the head's mean ≥ v0.8.0's mean − 0.5.

For #251: s3-echo ×3 on v0.8.0 and ×3 on the head (same transcript per N), in one blind Neon sitting. If it fails, the pointed-back deadline rule comes back and the PR is re-gated.

Result: **fail.** One blind agy task. Neon set its own point values (−10 wrong credit, −8 for a missing fact, a narrowing, or a wrong deadline, −2 minor), much steeper than earlier sittings.

| Run | v0.8.0 | #251 at efc455f2 |
|---|---|---|
| 1 | 98 (Rahul's action leaves out "shorter") | 82 (leaves out the 4.2 rating, which is also charged a second time as −2; narrows the video point to Spanish users) |
| 2 | 92 (narrows the video point to Spanish users) | 98 (Rahul's action leaves out "shorter") |
| 3 | 90 (credits the rating drop to Sara) | 84 (narrows the video point; Alex's deadline written as "then") |
| Mean | 93.33 | 88.00 (bar 92.83) |

The deadline rule alone doesn't close the gap: with run 3's "then" fixed, the head would be 90.67. The other losses (an omitted fact, the Spanish narrowing) also occur on v0.8.0, and three runs on an 8-point scale are noisy. As set before the sitting, the pointed-back deadline rule (#210's sentence, unchanged) is back in `MeetingNotesPrompt.swift` and #251 is re-gated.

## Re-gate (set before any result)

- Neon code review of the new head at 90+ with no open High or Medium.
- Fresh notes-only runs on the new head: ES2004a ×6, ES2008a ×2, s3 ×3, s3-echo ×6. Run N uses the same transcript on both builds. v0.8.0 gets fresh runs only for s3 ×3 and s3-echo runs 4–6; its other generated notes are reused.
- One blind Neon sitting scores every note from both builds again, v0.8.0's included. No score carries over from an earlier sitting. Point values are fixed in the packet so the judge doesn't set its own. Pass rules are the same: each mean is at least v0.8.0's − 0.5; no AMI fault class is worse by 2 or more runs; ES2008a scores no lower.

## Re-gate result (08757ec1, one blind Neon sitting, 2026-12-03 22:31 IST)

Every note from both builds was scored again, using the point values fixed in the packet. Neon's three departures from the ledger are listed below; none of them changes a verdict.

| Set | v0.8.0 | #251 at 08757ec1 | Bar | Result |
|---|---|---|---|---|
| AMI ES2004a ×6 | 88, 92, 89, 91, 92, 91 (90.50) | 92, 91, 91, 88, 92, 90 (90.67) | 90.00 | pass |
| AMI ES2008a ×2 | 92, 90 (91.00) | 90, 89 (89.50) | not lower than 91.00 | **fail** |
| s3 ×3 | 98, 98, 100 (98.67) | 100, 100, 100 (100.00) | 98.17 | pass |
| s3-echo ×6 | 99.5, 99, 98, 98, 97, 99.5 (98.50) | 99.5, 99.5, 99, 99, 99.5, 100 (99.42) | 98.00 | pass |

ES2004a fault classes, counted as runs out of 6 (v0.8.0 → head):
- brainstorm 2 → 1
- vague group step 3 → 2
- reconvene/liaise 1 → 1
- wrong credit 2 → 3
- repeated fact 1 → 2
- missing step, non-task action, "first year" stated as fact, invented decision: 0 → 0

No class is worse by 2 or more. The no-action retry fired in 0 of the 17 head runs.

ES2008a head notes:
- Run 2 has no group step (−2).
- Both head runs carry the "keep checking the website and email" non-task action; one v0.8.0 note does too.
- Neither head run lists the two role tasks (working design, technical functions). One v0.8.0 run, which reused older notes, listed them.

With 2 runs per side, a −2 in one note decides the result.

The pointed-back deadline case is gone: across 9 runs, no head note wrote "then", against 2 of 9 on v0.8.0.

Neon's departures from the ledger:
- It charged "for one more week" as a deadline (−2) in one v0.8.0 s3 note and one v0.8.0 s3-echo note.
- It charged one wording loss twice in one head s3-echo note.
- It named B01's missing step as its own class.

Correcting all three raises v0.8.0's s3 and s3-echo means and leaves every verdict the same.

#251 fails the ES2008a rule.

## Decision (release owner, 2026-12-03)

The release owner chose (a) for 0.10.0, then (c) for the next release, and rejected (b).

- **0.10.0 ships without #251.** Meeting notes stay on v0.8.0's prompt. The gate was fixed before the results, and the head failed it. Rerunning only ES2008a at ×6 after a fail would change the test to fit the result, so (b) was not approved as a way to rescue this head.
- **(c), a targeted fix:** the head's gains on ES2004a, s3 and s3-echo (no "then" deadlines) are worth keeping. The fix is one targeted change for the ES2008a gaps and nothing else:
  - the group step;
  - the role tasks handed out at the end (working design, technical functions);
  - the "keep checking" reminder written as an action.
- **Next sitting, set before any result:**
  - a full re-gate of the new head in one blind Neon sitting, with every packet on both sides scored again, using the same point values and rules;
  - ES2008a goes to ×6 per side for every candidate from now on, because ×2 is too small for a "not lower" rule;
  - everything else stays as before.
- **Merge:** #251 stays open and unmerged until that sitting passes, then merges into the release after 0.10.0.
- **agy order:** the sitting waits for the 0.10.0 fix-PR reviews (T-01a23bcd). It runs as one call, with no retry on a 429.

### The change for (c)

The actions bullet gains two clauses and the recap rule covers roles. The examples are not taken from the eval.

1. Work handed out to named people or roles for after the meeting ("Maya, you'll take the budget, and design does the mockups") is one action per part, alongside any separate group step. Its owner is the person it was handed to, or null with the role named in "text" when only a role was named.
2. An ongoing reminder with no concrete task to finish ("keep an eye on the shared folder") is not an action.
3. The recap rule's "named person" also covers a named role, because ES2008a hands out its role tasks in the closing wrap-up.

At 7dac7640, Neon's review scored 82 (3 Medium). The role owner was undefined, the recap rule would have dropped role tasks, and the PR description was stale. The fixes above were made before any runs at that head were used. At e23294d5 Neon scored 96 with no High or Medium. One Low, ending the recap sentence at "is a new action" so the wording pulls less toward a role owner, is left open: a prompt change would void the re-gate runs at e23294d5, and the owner rule already says a role-only owner is null.

The group-step sentence itself is not changed, because rewriting it is what broke #210.

## Second re-gate result (e23294d5, one blind Neon sitting, 2026-12-03 18:18 UTC)

Every note from both builds was scored again with the ledgers fixed in the packet (the same text as the first re-gate). The rules were set before the result.

| Set | v0.8.0 | #251 at e23294d5 | Bar | Result |
|---|---|---|---|---|
| AMI ES2004a ×6 | 88, 92, 89, 91, 92, 91 (90.50) | 91, 89, 92, 92, 91, 92 (91.17) | 90.00 | pass |
| AMI ES2008a ×6 | 92, 91, 92, 92, 92, 90 (91.50) | 92, 92, 92, 91, 92, 92 (91.83) | not lower than 91.50 | pass |
| s3 ×3 | 98, 98, 100 (98.67) | 99, 98.5, 100 (99.17) | 98.17 | pass |
| s3-echo ×6 | 99.5, 99, 98, 98, 97, 99.5 (98.50) | 99.5, 99.5, 99.5, 99.5, 99, 100 (99.50) | 98.00 | pass |

ES2004a fault classes, as runs out of 6 (v0.8.0 → head):

| Fault class | v0.8.0 | head |
|---|---|---|
| vague group step | 3 | 1 |
| brainstorm | 2 | 0 |
| wrong credit | 2 | 1 |
| repeated fact | 1 | 1 |
| reconvene/liaise | 1 | 2 |
| missing step, non-task action, "first year" stated as fact, invented decision | 0 | 0 |

No class is worse by 2 or more.

On ES2008a, every head note keeps the group step, and none lists a "keep checking" reminder. Two v0.8.0 notes leave out the role tasks. The no-action retry fired in 0 of the 21 head runs. "then" deadlines appear in 0 of the 9 head s3 and s3-echo notes, against 2 of 9 on v0.8.0.

Neon's departures from the ledger:
- It charged "for one more week" as a deadline twice.
- It counted the missing role tasks as omissions rather than as the group-step class.
- One omission it charged in B07 is arguable.

All three fall on v0.8.0 notes. Reading each one the other way leaves every verdict a pass: v0.8.0's s3 mean would rise to 99.17 and its s3-echo mean to 98.75, both still within the bar.

Neon's code review at e23294d5 scored 96, with no High or Medium. #251 passes its gate and merges for the release after 0.10.0.
