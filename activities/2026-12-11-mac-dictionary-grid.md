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

- Words are cards in an adaptive grid: as many 240 point columns as fit.
  The window's 880 point minimum shows two columns, 900 points two, and
  1400 points four. The 720 point cap is gone.
- Each card shows the word, "Prioritized" when it is, and up to two lines of
  heard-as forms (all of them in the tooltip). Every card reserves those two
  lines, words with no heard-as included, so cards and their ⋯ line up.
- The ⋯ menu and right-click (Edit…, Prioritize, Delete) work on the whole
  card, the strip right of the ⋯ included.
- The editor opens in the card's place, with its controls on two lines so
  they fit the narrowest card. Opening it, or adding a heard-as in it, keeps
  the scroll position and scrolls just enough to show the whole editor.

## Verification

GitHub CI passed. On the Mac mini, a signed 0.13.0 (100) ran in test mode under
the app lock at 1400, 900 and 880 points. The ⋯ menu, right-click,
Prioritize, editing three heard-as forms at both widths, Escape, and Delete
all worked. That run found the short no-heard-as cards and the right-click
strip fixed above. A recheck on 375bba8d confirmed equal card heights and a
shared ⋯ height in each row at 880 and 1400 points, and the right-click
strip. A last check on cbcc8c5b, at 880×760 points and scrolled part way,
found no jump to the top in any frame of the clip. Opening the editor on
the bottom row, two Add a heard-as clicks, and removing a form all kept Save
and Cancel in view. `swift test` failed one
DraftInsertTests case on that machine because another app's Keychain
prompt held secure input. The PR touches no VoiceIQCore code, and CI's run
of the same tests passed.

That run also found an older bug: an editor opened on the bottom row started
below the fold, and the scroll position reset when it opened. The pane now
keeps its position and scrolls only as far as it needs to show the whole
editor, on opening and after each Add a heard-as.
