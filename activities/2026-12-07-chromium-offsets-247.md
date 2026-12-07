# 2026-12-07: Text before the caret past a second paragraph in Chromium (#247)

## Why

In a Chromium rich field, the selection offsets skip the "\n" that AXValue writes for each block break. Past a second paragraph, the caret offset indexed AXValue too early. In Gmail, after "Hi Priya," Return "Thanks for the note." Return, offset 29 pointed at "." in the value. The dictation was fitted after "…the note": a leading space, and its first word lowercased. #246's empty-line check never ran, because the offset didn't land on a "\n".

## Change (PR #322)

- `AXInserter.surroundingText`: in web content with a line break, it reads `AXStringForRange(0, selection end)` and walks it with AXValue (`PasteCheck.valueRange`). Then the #246 marker check runs. Text that doesn't line up leaves the offset as it reads.
- `DraftSpan.replacement(from:to:loosely:)`: a swap still counts as landed when only line breaks after the draft read back fewer. This comes from the comment on #247: the empty line below dropped out of Gmail's value, and the pill wrongly said "Couldn't see the text land".

## Verification (Mac mini, thread T-01a24fe2, signed 0.11.0 (97) at 2a6e8ce2, test mode)

- `swift test`: 598 tests, 1 skipped, 0 failures.
- Setup: a local contenteditable page in Chrome (a `<div>` per line), speech from `say` WAVs. The test key has no LLM Gateway access, so the writer didn't run and each dictation went in as heard.
- a) "Hi Priya," / "Thanks for the note." / an empty line. The old build (0.10.0 (96)) gave "\u00A0the revised proposal…" after "note.". The new build puts "The revised proposal will reach you by Friday." on the empty third line.
- b) Caret at the end of "Thanks for the note.": " It was really helpful…" continues that line.
- c) Caret on a blank line between "Thanks for the note." and "Best regards". The old build gave "&nbsp;please review…". The new build gives "Please review the attached budget numbers." with nothing joined.
  - Known: Chrome's AXValue leaves out that blank paragraph, so the text after the caret reads as "Best regards" on the same line. The paste ends with a line break, and the blank line moves below the new text instead of being filled.
- c2) Caret at the start of "Best regards": the text goes on its own line.
- d) Caret at the end of "Hi Priya," with an empty line below: a draft showed, and the swap counted as landed though the empty line dropped out of the value. No "Couldn't see the text land".
- e) TextEdit: unchanged.
- Settings were restored exactly, the 0.10.0 (96) build was reinstalled, and the scratch files were removed. Safari and Gmail weren't used.

## Review (Neon, gemini-4-neon-high, on BlueLobster)

- First pass at 4037d4e3: 84/100. Medium: the mapping gave up past two or more blank paragraphs, which AXValue writes as one "\n". Low: `DraftSpan.replacement` dropped the whole "\n" tail when only part of it was dropped. Both were fixed in 2b6d8a80, with unit cases; CI was green. Usage: 109,279 tokens; weekly 57.83% → 57.12%, 5 h 37.66% → 34.80%.
- Re-review at 2b6d8a80 (base 4037d4e3): 97/100. Both findings were closed, and there were no new findings. Usage: 59,314 tokens; weekly 56.03% → 55.69%, 5 h 30.46% → 29.07%.
- The two blank-paragraph cases are covered by unit tests only. The Mac cases above don't touch them.
