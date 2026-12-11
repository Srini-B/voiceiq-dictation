# 2026-12-11 — Mac Dictionary back to a grid

## Why

cyron asked for Dictionary entries in a grid at every window size: one
column of rows looked empty in a wide window.

The grid of cards came in on 2026-10-26 (42b0c4a6, "Mac: two-column History,
Dictionary grid"). Redesign step 5 on 2026-11-28 (d7589d94, PR #155) replaced
it with hairline rows capped at 720 points. That followed the redesign
thread's own mockup of "one plain column" (Wispr Flow's Dictionary page was
the reference); nobody had asked for the list.

## Change

- Words are cards in an adaptive grid: as many 240 point columns as fit, so
  a narrow window has one column and a wide one four or more. The 720 point
  cap is gone.
- Each card shows the word, "Prioritized" when it is, and up to two lines of
  heard-as forms (all of them in the tooltip). Every card reserves those two
  lines, so cards in a row line up.
- The ⋯ menu and right-click (Edit…, Prioritize, Delete) work on the whole
  card.
- The editor opens in the card's place, with its controls on two lines so
  they fit the narrowest card.

## Verification

See the PR for the Mac mini check on the signed app in test mode.
