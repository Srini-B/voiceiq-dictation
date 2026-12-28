# 2026-12-28: Continuous dictation (#483)

Fast speech is the usual case. Changing the pause timer would miss false stops inside a turn. We kept capture, provider settings, draft timing and the raw history field unchanged. The shared text path repairs narrow English patterns and checks writer output locally. A failure uses the existing fallback rather than spending another request or guessing a missing word.

Offline controls pair run-ons and false stops with paced text, then inject changed conditions, negations, questions and amounts. Review caught a false rejection of equivalent money formats, so the guard reuses the existing number parser. No live accuracy claim or personal recordings. Revert the PR to restore prior behavior; no stored data changes.

The Mac mini ran the first five tests against unchanged production code (41 failed assertions) and the first normalization revision (all five passed, 41 focused tests passed). Neon scored that revision 58: checking entire replies rejected unrelated normalizations and text already in the field. The revision compares matching continuations before layout, checks local anchors around negations and conditions, and covers explicit questions, amounts, idioms and weekday suffixes.

The active/passive control caught “Ann never pays” changing into “Ann is never paid” in both directions. After the fix, Neon scored the revision 94 with no High or Medium. The Mac mini passed 43 focused tests, 866 package tests and both unsigned app builds, with the language and clipboard exclusions and one keyboard-layout skip. The remaining Low concerned ambiguous contractions before negation. Keep these markers rather than guessing whether “I’d” means “I had” or “I would”. The PR records the exact revisions, commands and later checks.
