# 2026-12-28: Continuous dictation (#483)

## 29 December: deferred from 0.30.0

After eight blocked reviews, #486 closed unmerged. `keep/continuous-repairs-486` preserves #483, #484 and the last reviewed revision (100750c2). The original branch retains the unreviewed follow-up af08b7c5. The reports remain on BlueLobster under `~/agy-reviews/voiceiq-c54f-486*.json`.

Reverting #484 and #483 in that order restores the v0.29.1 formatting sources and the exact #482 cloud service and tests. The revert leaves Stop and insertion code untouched. Its PR records the differential test against v0.29.1 and the build checks. Parity includes the old limitations, not a guarantee that a writer preserves meaning. Reintroduce the feature only after reviewing the remaining failures on the retained branch.

## Original implementation

Fast speech is the usual case. Changing the pause timer would miss false stops inside a turn. We kept capture, provider settings, draft timing and the raw history field unchanged. The shared text path repairs narrow English patterns and checks writer output locally. A failure uses the existing fallback rather than spending another request or guessing a missing word.

Offline controls pair run-ons and false stops with paced text, then inject changed conditions, negations, questions and amounts. Review caught a false rejection of equivalent money formats, so the guard reuses the existing number parser. No live accuracy claim or personal recordings. Revert the PR to restore prior behavior; no stored data changes.

The Mac mini ran the first five tests against unchanged production code (41 failed assertions) and the first normalization revision (all five passed, 41 focused tests passed). Neon scored that revision 58: checking entire replies rejected unrelated normalizations and text already in the field. The revision compares matching continuations before layout, checks local anchors around negations and conditions, and covers explicit questions, amounts, idioms and weekday suffixes.

The active/passive control caught “Ann never pays” changing into “Ann is never paid” in both directions. After the fix, Neon scored the revision 94 with no High or Medium. The Mac mini passed 43 focused tests, 866 package tests and both unsigned app builds, with the language and clipboard exclusions and one keyboard-layout skip. The remaining Low concerned ambiguous contractions before negation. Keep these markers rather than guessing whether “I’d” means “I had” or “I would”. The PR records the exact revisions, commands and later checks.

The 0.30.0 release review found three more cases. Before editing production code, the Mac mini ran the new tests on main a2d144a7: 35 failed assertions across three methods. The writer rejected a corrected recipient and a standalone “No” but silently accepted changed amounts in positive statements. The follow-up keeps the existing writer and fallback paths, resolves the repeated instruction before checking meaning and compares explicit amounts regardless of sentence type. The inserter change is separate.

Neon scored the first follow-up 84. The Mac mini reproduced 18 failing assertions on 2746989a, including Codex’s dropped surname case. Comparing only the next word missed changed names and treating “calls” as a verb rejected unrelated grammar edits. Track withdrawn names through consecutive corrections and check the surviving recipient before folding punctuation or verb forms.

Further Mac fixtures reproduced changed names after hesitations, lost spoken quotes, weight and currency confusion, and duplicate text on a rejected field restart. The guard now tracks specific corrected recipients, compares amounts after decimal normalization, and applies the existing echo check to a rejected restart. The [PR](https://github.com/Srini-B/voiceiq-dictation/pull/484) records the red cases, exact-head checks and review usage. These offline tests do not measure speech recognition accuracy.

Review also exposed the cost of treating every word after a repeated verb as a name: “call collect” dropped the only recipient. Require a capitalized replacement before removing a name, even though that leaves more lowercase input untouched. The Mac mini reproduced misplaced times and “Asked Jo” becoming “Ask Jo”. Both checks passed on repeat after comparing phrase boundaries and keeping tense separate from subject agreement.
