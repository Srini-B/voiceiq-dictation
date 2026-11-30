# Gmail drafts: a space read back as U+00A0, and the empty body's line break

**When:** 2026-11-30, for 0.9.0 (PR #223).

**What:** In Gmail in Chrome the first two dictations after each launch kept the raw draft ("Kept as heard. Paste last has the written text"); 0.8.0 did it too. The message body (AXTextArea, "Message Body") reads the space pasted before the draft back as U+00A0: "Hi Priya," became "Hi Priya,\u00A0I wanted to follow up on the budget review from last week." `DraftLedger.add` needed an exact match, so the draft was never recorded, FieldDraft logged "went in but not as one exact insert", and after two such misses Chrome got no more drafts until restart.

**Second case:** the Mac run of the first fix passed "Hi Priya," but failed on an empty body, which reads as "\n" (1 unit, caret 0). The draft's paste replaced that line break, so the field read the 47-unit draft alone ("the field grew by 46"). `DraftLedger.add` now counts a draft that took the place of an empty line's "\n": the whole empty body, a new line after a greeting, or a line above a signature (the last two from Fable 5.2's re-review, probed in Chromium).

**Fix:** `DraftSpan.held(in:)` reads a span as the field holds it, matching a space and U+00A0. The ledger records the draft as held, so the swap still replaces exactly its span; the swap's own read-back, its "nothing to write" check and the ⌘V selected-text check use the same match, since the written text's pasted space reads back as U+00A0 too (Fable 5.2 review). A debug line logs the inserted length and how much the field grew when a draft is misread.

**Verification:** swift test and a signed, notarized build in test mode on the Mac mini; Gmail in Chrome dictations 1 and 2 after launch, and TextEdit. Results: see PR #223.
