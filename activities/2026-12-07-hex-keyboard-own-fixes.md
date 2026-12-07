# Hex keyboard issues fixed on our side, 7 Dec 2026

The 7 Dec upstream watch listed four Hex keyboard issues to report to Hex. cyron decided on 7 Dec not to file them upstream: "No, just fix it on our side".

| Issue | Where it stands |
|---|---|
| Autocorrecting a single-quoted word deleted its closing quote | Already fixed by patch 0020 (#299) |
| Deleting a selection left a stale host shadow | Already fixed by patch 0021 (#299) |
| Two Swift 6 warnings in `FullKeyboardView.scheduleRefreshFromModel` | Fixed here, patch 0022 |
| Host edits outside `withOwnEdit` | Trackpad selection delete fixed, patch 0023; the rest need no change (below) |

## Patch 0022

The `RunLoop.main.perform` block in `scheduleRefreshFromModel` touched main-actor state (`modelRefreshPending`, `refreshFromModel()`) from a nonisolated closure. The block runs on the main thread, so its body is now wrapped in `MainActor.assumeIsolated`. Behaviour is unchanged.

## Host edits outside withOwnEdit

`withOwnEdit` makes a `textDidChange` that arrives during the edit count as Hex's own echo. An own echo keeps the typing state. An outside change resets it: `forgetTypingContext`, `tokenTaps`, `swipedWord`, `adaptiveTouch?.forget()` and `retroactiveRepair.cursorMoved()`.

- **No change needed:** the paste in `+FullAccess`, the delete-swipe words and their restore (`DeleteWordSwipe`), and undo dictation (`FullKeyboardView`). Each calls `forgetTextAroundKeys()`, edits, then calls `textDidChange()` itself, outside any fence, so the state resets whether or not the edit were wrapped.
- **No change needed:** the Hangul edits (`+Hangul`). They already count as own echoes through `korean.isUpdating`.
- **Fixed, patch 0023:** the trackpad selection's Delete, Cut and Dictate replacement (`+Selection`, `deleteSelectedRange`). These called only `didEdit()`, which neither forgets the context nor calls `textDidChange()`.
  - Example (Neon, on #318): type `hello wro`, latch the trackpad, select `ro`, then Delete and type `a`. The taps for `wro`, Adaptive touch, the finished and staged words, the retroactive repair and the dismantled correction all survived. If `a` arrived before the host's change notice, the shadow made that notice look like an own echo, so the reset never ran.
  - `deleteSelectedRange` now resets these the way `trackpadMovedCursor` does, then makes the cursor move and the deletes inside `withOwnEdit`.
  - Cut and Delete close the selection session before they edit. A host that reports the change synchronously no longer gets it logged as a host edit dismissing the selection.

## Checks

The sync script rebuilds the vendored file from Hex `7b1d4281` plus patches 0001–0023, byte for byte. The Mac mini build and KeyboardTests results are in the PR.

No new test for 0023: KeyboardTests drives typing through a test field but has no two-thumb trackpad selection, so the existing suite is rerun.
