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
  Deleting a note still asks first, as on the Mac, since it removes the only
  copy of the audio: its swipe has no full-swipe delete and opens the alert.
  Swipe fills use the light accent in both appearances (white on the dark
  accent read 2.8:1); Rename uses a dark grey. So that no action is
  swipe-only, a note's page now has Rename… and Delete… in its More menu and
  a dictation's page has a Delete button.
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
  pointer's spot. The ⋯ is secondary-coloured so it reads on the blue
  selection, and right-click covers the whole row.

## Not covered

- Transcript lines in a note (touch and hold on iPhone, right-click on Mac)
  are lines of text inside a page, not list rows, so the row rule does not
  apply to them; a swipe or a ⋯ per line would not fit. Decided here, not
  pending.
- Settings rows (the Mac's "Press Return after pasting" app list and its
  minus buttons) are out of scope.


## Verification

- On the Mac mini at c4285ae9: `swift test` 377 tests, 0 failures; unsigned
  VoiceIQ and VoiceIQiOS builds exit 0. CI (VoiceIQCore tests, App and iOS
  builds) gates the merge on the final head, which includes main after #189.
- iPhone 18 Pro and iPad Simulators (iOS 27, no iCloud), main vs the branch:
  every swipe tapped. Prioritize moves the word to the top, Copy fills the
  pasteboard, Delete is red and removes the row; the Notes Delete opens the
  alert and a fast full swipe only reveals it; Rename and Folders open their
  alert and sheet; the note page's Rename… and Delete… update the iPad list
  beside it at once. The Rename swipe showed the list's pale accent in dark
  mode; fe829b5b gives it a fixed dark grey.
- Mac Dictionary, History and Meetings rendered from the real view sources
  (a scratch SwiftPM window, not the signed app; scratch data folder), light and dark, unselected and
  focused and unfocused selection: the ⋯ reads on the selection, covers no
  text (titles truncate about 30 pt sooner), opens from anywhere in its
  22 pt frame, and right-click on a row's empty area opens the same menu.
