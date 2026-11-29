# Dictionary "Prioritized" label; iPhone Return to Apps page removed

2026-11-29. Asked by cyron: the star on Dictionary rows was unclear, and the
iPhone Settings › Return to Apps page was of no use to users.

## Why

- The star meant "prioritize": starred words go first in the vocabulary sent
  with each dictation (capped at 100 words and 2 KB, and 10 "heard as" fixes),
  and sort to the top of the list. A bare star said none of that, and on every
  row it looked like a favourite or a required mark.
- Return to Apps listed every app the keyboard was used in, with bundle IDs and
  a field for a custom URL scheme. Returning needs no setup: VoiceiQ brings the
  app back by bundle ID, then by its built-in return link, else shows swipe-back.

## What changed

- Mac and iPhone Dictionary: no star button. "Prioritize" / "Don't Prioritize"
  is in the row's context menu (right-click on Mac; touch and hold on iPhone; not a
  swipe, which would take away swipe-to-remove). A prioritized row shows "Prioritized". A hint says how to
  prioritize and what it does, only once it can matter: past 100 words, or when
  a word is prioritized already (user-added words already rank above learned
  ones). The stored `starred` field, its sync and its
  ranking are unchanged, so existing stars become "Prioritized" words.
- iPhone Settings: the Return to Apps section is gone. `HostReturn` keeps only
  the return itself; the per-app record list and the override editor that fed
  the page are removed, and their stored data is cleared on launch. Saved
  custom return links are no longer used: with no page left to fix a wrong
  one, the built-in table is the safer default.
