# 2026-12-07: copied-text offer, #277 Lows, keyboard memory check

## Why

- cyron, 4 Dec: after a copy the keyboard showed "Add copied text to
  Dictionary" and it never went away while typing; only dismissing the
  keyboard cleared it.
- #277 held the Lows left by the Neon reviews of #242 and #278. The
  0.11.0 and 0.12.0 pre-release reviews kept one open: a push within the
  50 ms refusal wait could double `好.` after `好.`.
- The 4 Dec A/B found no memory regression but left no guard. The
  scripts from it became a pre-release check.

## What changed

- The copy offer ends at the keyboard's first own edit or any host report
  of other text, selection or field.
- Drafts: the #277 Lows, listed in the commit. Running New-1's stricter
  test (`ok` alone) on the Mac mini found that after clearing a refusal,
  a report `ok` read as a word-cut window of `ok ok`, so the check called
  it clean and the written text was lost. A whole report equal to the text
  before now counts as the refusal.
- `scripts/keyboard-memory/check.sh`, run before each release
  (RELEASING.md). Not in Safari (cyron, 7 Dec 04:05 UTC: no Safari until
  he says otherwise): it types in the field zoo.

## Decisions

- Budget from main at 0.11.0 (e2e7efd4), four zoo sessions on the iPhone
  18 Pro iOS 27 Simulator: steady 38.7 to 42.6 MB (emoji), kernel peak
  48.4 to 50.8 MB, growth over 10 reopens -0.2 to 0.6 MB. Budget 46 / 56 /
  3 MB: about 4 MB of room, under iOS's limit near 60 MB. Simulator
  sessions with the Safari host before the rule (try6, try7) are not used.
- Left open: L2 (keys held during a check planned from a moving context),
  L-new-3 (a few fresh-copy shapes decline the draft; nothing lost), and
  the Safari edit-menu selection. Safari checks are skipped under the
  rule.
- Not taken here (Hex upstream watch, 7 Dec): Blurt f28c331, 15f4547,
  5561ed6 and the in-keyboard recording ideas; each is its own change.

## Review

Neon (gemini-4-neon-high, one-pass recipe on BlueLobster) scored r1 to r8
82, 84, 83, 85, 87, 88, 89 and 94. Every finding was fixed, Lows
included; r8's one Low (no report after the Deletes now stops) landed in
83aa5934 with Neon's exact fix, so no further call was made. Cost of the
last three calls, `.usage` total tokens and gemini-weekly remaining:
r6 188,301 (0.633 → 0.623), r7 114,867 (0.607 → 0.600), r8 106,791
(0.584 → 0.578). KeyboardTests on the Mac mini at 83aa5934: 104 tests,
0 failures. Memory check PASS at 874315eb (38.8 MB steady, 49.5 MB peak,
-0.1 MB growth); later commits touch only DraftCheck.
