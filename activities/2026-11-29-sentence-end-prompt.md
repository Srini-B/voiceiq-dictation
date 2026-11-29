# 2026-11-29: The writer decides after "to", "will", "that" and "with"

A follow-up to the line-break decision
(`activities/2026-11-29-line-break-decision.md`, pull requests #215, #218 and
#219). A Claude Fable 5.2 review of those pull requests found that the
writing prompt joined finished sentences.

## Why

`PromptV1.fieldSection` told the writer that text ending in "should, will,
to, the, a, and, with, that" stops in the middle of a sentence, "even when
RAW starts with a capital letter". Four of those words can end a sentence.
After a field that read "Yes, I will", the dictation "Thanks for the
reminder." went in as "Yes, I will thanks for the reminder". The review
measured the 0.8.0 prompt keeping that full stop in 4 of 5 calls, and
main's prompt in 0 of 5.

`ValidationGate.continuingSentence` had the same fault for "with". When the
writer did put a full stop after "She's the one I spoke with", the check
removed it.

## What changed

- `ValidationGate.needsMore` is the one list of words that need more after
  them: "should", "the", "a", "an" and "and". `PromptV1.fieldSection` prints
  that list, so the prompt and the check cannot name different words.
- "To", "will", "that" and "with" are in neither place. The prompt has no
  rule for them, so after one of them the writer decides, and the check
  keeps the writer's full stop.
- The prompt's example for a sentence that continues is now `after "So we
  should", RAW "Ask the vendor." is written "ask the vendor"`. The sentence
  about a finished thought has an example too: `after "Yes, she will", RAW
  "Thanks again." is written ". Thanks again."`. The rest of the prompt is
  unchanged.
- `eval/dictation/sentence.py` is new. It has 48 fields that end without
  closing punctuation. Each case says whether the dictation continues the
  sentence or starts a new one. The eval sends the app's own prompt and
  reads the reply through the app's own parsing, checks and fitting
  (`eval/promptdump`).

"Should" can end a sentence too ("Yes, we should"). It stays in the list,
because the check exists for the D-set case `clean_field`: "I think we
should" + "Push the launch to next week.", where the writer has put a full
stop before "Push".

## Checks

All runs use GPT-6 Luna at effort none on the LLM Gateway. "Main" is
52fb1915.

`eval/dictation/sentence.py`, 48 cases, 5 calls each. A call is right when
the field reads as the case wants after the insert.

| Case | Wants | Main | Branch |
|---|---|---|---|
| "I don't want to" + "Ask Meera if she can cover." | new sentence | 0 of 5 | 0 of 5 |
| "Yes, I will" + "Thanks for the reminder." | new sentence | 0 of 5 | 5 of 5 |
| "She's the one I spoke with" + "She'll call back tomorrow." | new sentence | 0 of 5 | 5 of 5 |
| "I agree with that" + "Let's move on." | new sentence | 3 of 5 | 5 of 5 |
| "we need to" + "Call the venue." | continues | 5 of 5 | 5 of 5 |
| "Please share this with" + "Alice tomorrow." | continues | 5 of 5 | 5 of 5 |

| All 48 cases | Main | Branch |
|---|---|---|
| New sentence, right | 8 of 90 | 38 of 90 |
| after "to" | 4 of 20 | 5 of 20 |
| after "will" | 0 of 15 | 9 of 15 |
| after "with" | 0 of 25 | 16 of 25 |
| after "that" | 4 of 15 | 8 of 15 |
| after "should" | 0 of 15 | 0 of 15 |
| New sentence, calls with a spoken word missing | 22 | 16 |
| Continues, right | 145 of 150 | 145 of 150 |
| Continues, calls with a spoken word missing | 5 | 5 |
| Full stops from the writer that the check removed | 17, all after "with" | 2, both after "should" |
| Writer p50 / p90 | 1.49 s / 1.54 s | 1.50 s / 1.61 s |

No case scored lower on the branch than on main. The 5 misses where the
dictation continues are one case on both builds: "I'm meeting with" + "The
design team at three." loses "The design team at" and reads "I'm meeting
with three".

`eval/dictation/linebreak.py`, 57 cases, 3 rounds:

| Build | Placement | Wrong breaks | Missing breaks | Writer p50 / p90 |
|---|---|---|---|---|
| main | 98.6 | 0 | 6 | 1.53 s / 1.60 s |
| branch | 99.1 | 0 | 4 | 1.52 s / 1.61 s |

One of the branch's 4 missing breaks is in `doc_paragraph_single_breaks`,
which main got right 3 of 3 times. Run 20 times, that case is right 20 of 20
on main and 18 of 20 on the branch: twice "Wednesday: …" stayed on the
"Tuesday: …" line.

D-set (D1, D2, D4, D5) on the same STT transcripts, 2 rounds a run, 76 calls.
The three runs were made one after the other. Claude Fable 5.2 judged D4
blind: one packet of the 23 distinct outputs, without the run or the round.

| Run | D1 | D2 | D4 | D5 | Writer p50 / p90 | End-to-end p90 |
|---|---|---|---|---|---|---|
| main | 100 | 98.5 | 91.4 | 100 | 1.61 s / 2.09 s | 2.83 s |
| branch, run 1 | 100 | 98.6 | 92.0 | 100 | 1.62 s / 2.12 s | 2.75 s |
| branch, run 2 | 100 | 98.4 | 90.9 | 100 | 1.59 s / 2.13 s | 2.77 s |

The largest drop is 0.5 (D4, run 2). It comes from one long dictation with
no field, a prompt this change does not touch. Two earlier runs of main the
same evening had a writer p90 of 1.87 s, so main alone moves by more than the
0.04 s between the builds here.

`clean_field` ("I think we should" + "Push the launch to next week."), 40
calls on the branch: 38 right, and 2 wrote "push it to next week". Main
dropped "push the launch to" in 5 of 60 calls.

`eval/dictation/echo.py`, 99 calls: the writer repeated field text in 1 call
on main and 0 on the branch. None reached the field on either build.

`ValidationGateTests` runs in CI. The Swift tests were not run locally.

## Wordings that were tried and dropped

Each was measured with the same evals.

- A test on the field alone ("is the text before the cursor a whole
  sentence?") got 50 to 57 of 90 new sentences right. It also put a full
  stop before "Push the launch" in `clean_field` in up to 17 of 20 calls,
  wrote ". And" where a sentence continued, and dropped pronouns.
- A sentence saying that a thought can end in "to", "will", "that" or "with"
  made the writer drop "push the launch to" in 25 of 60 `clean_field` calls.
- A clause "and so does text that is not yet a sentence" cost line breaks:
  `doc_address_line` 5 of 15 and `doc_paragraph_single_breaks` 4 of 15
  (main 15 of 15 on both).

## Known gaps

- "I don't want to" + "Ask Meera if she can cover." still joins in 5 of 5
  calls. No wording moved it, not even one that used that field as its
  example. After "to", 5 of 20 new sentences are right.
- After "should" a new sentence is never right (0 of 15). The writer joins
  it, and when it does not, the check removes its full stop: "Yes, we
  should Thanks for flagging it." in 2 of 5 calls.
- 52 of 90 new sentences are still wrong. When the writer joins one it
  sometimes drops spoken words: "That's who I'm going with at nine." in 2
  of 5 calls.
- "Yes, I will" + "Thanks for the reminder." is close to the prompt's new
  example. The other "will" cases score lower (4 of 10).
- `doc_paragraph_single_breaks` misses its line break in 2 of 20 calls
  (main 0 of 20).
- Each case has 5 calls, so a difference of one or two calls on a case is
  noise.

## Rollback

Revert the pull request. The prompt is a constant in the app and nothing is
stored.
