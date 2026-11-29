# One row-action pattern: swipes on iPhone and iPad, a ⋯ menu on Mac

2026-11-29. cyron, after #187: offering swipe to delete, long press to
prioritize, a ✕ to delete and right-click to prioritize across platforms was
bad UX. He asked for swipes for everything on iOS and iPadOS and an overflow
menu on Mac.

## What changed

- iPhone and iPad. Every list-row action is a swipe: the row's own actions
  on the leading edge, Delete on the trailing one. Dictionary: Prioritize /
  Don't Prioritize, Delete. Home: Copy, Delete (Share stays on the
  dictation's page). Notes: Folders, Rename, Delete (Delete from #189). The
  ⋯ buttons on Home and Notes rows and every touch-and-hold row menu are gone.
  Deleting a note from the list no longer asks first, as #189's swipe already
  did.
- Mac. `RowMoreMenu` / `.rowActions` (App/Sources/DesignSystem/Components.swift):
  an always-visible ⋯ at the row's trailing edge holding every row action,
  with the same items on right-click. Dictionary: Prioritize, Delete (the ✕
  is gone). History: Copy, Retry Transcription, Delete (they were on
  right-click only); recovered recordings keep their Retry button and move
  Discard from a ✕ into the menu. Meetings: Folders, replacing the hover-only
  folder button.
- The Dictionary hint now says to swipe right (iPhone) or use a word's ⋯ menu
  (Mac).
- Always visible rather than on hover, so nothing depends on finding the
  pointer's spot.
