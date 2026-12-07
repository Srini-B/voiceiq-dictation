# Hex keyboard issues fixed on our side, 7 Dec 2026

The 7 Dec upstream watch listed four Hex keyboard issues to report to Hex. cyron decided on 7 Dec not to file them upstream: "No, just fix it on our side".

| Issue | Where it stands |
|---|---|
| Autocorrecting a single-quoted word deleted its closing quote | Already fixed by patch 0020 (#299) |
| Deleting a selection left a stale host shadow | Already fixed by patch 0021 (#299) |
| Two Swift 6 warnings in `FullKeyboardView.scheduleRefreshFromModel` | Fixed here, patch 0022 |
| Host edits outside `withOwnEdit` | No change; see below |

## Patch 0022

The `RunLoop.main.perform` block in `scheduleRefreshFromModel` touched main-actor state (`modelRefreshPending`, `refreshFromModel()`) from a nonisolated closure. The block runs on the main thread, so its body is now wrapped in `MainActor.assumeIsolated`. Behaviour is unchanged.

## Why the withOwnEdit sites stay as they are

`withOwnEdit` makes a `textDidChange` that arrives during the edit count as Hex's own echo. An own echo keeps the typing state. An outside change resets it: `forgetTypingContext`, `tokenTaps`, `swipedWord`, `adaptiveTouch?.forget()` and `retroactiveRepair.cursorMoved()` (`FullKeyboardEngine.textDidChange`).

The sites outside `withOwnEdit` replace text in ways that should reset that state:
- the paste in `+FullAccess`;
- the delete-swipe words and their restore (`DeleteWordSwipe`);
- undo dictation (`FullKeyboardView`);
- a trackpad selection delete (`+Selection`).

Each calls `forgetTextAroundKeys()` or `didEdit()`, but those don't clear `tokenTaps` or Adaptive touch. Wrapping the sites would let stale taps survive a paste or a word delete, so the outside-change path is the right one there. The Hangul edits (`+Hangul`) already count as own echoes through `korean.isUpdating`.

## Checks

The sync script rebuilds the vendored file from Hex `7b1d4281` plus patches 0001–0022, byte for byte. The Mac mini build and KeyboardTests results are in the PR.
