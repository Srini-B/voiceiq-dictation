# 2026-12-07: Restore the clipboard only after the app reads the paste

## Why

`PasteInserter` wrote the dictation to the clipboard, posted ⌘V and put the user's old clipboard back after a fixed 1 s. An app that reads the paste later than that, such as a busy Electron app or a remote desktop client, got the old clipboard and pasted the wrong text. Nothing caught it. PasteCheck can't read most of those fields, and where it can, the wrong text still counts as a change in the field.

Hex fixed the same bug in `b494462ca` ("macOS: restore the clipboard only after the app reads the paste", MIT, github.com/anomalyco/hex). This change follows its approach, rewritten in Swift (credit in THIRD_PARTY_NOTICES.md).

## Change

- The paste item still carries the session marker and the transient and auto-generated markers as data. `.string` is now only promised through an `NSPasteboardItemDataProvider` (`LazyText`). The pasteboard asks it for the text when an app reads the clipboard, and that request is the read signal.
- After a read, the snapshot comes back at whichever is later: 1 s after ⌘V (`restoreDelay`, as before) or 0.25 s after the read. The 1 s floor stays because a clipboard manager that ignores the transient marker may read before the target app, and the floor keeps that case no worse than before. The `changeCount` and session-marker guard is unchanged.
- If nothing reads the text within 2 s of ⌘V (`readDeadline`), the text is written out as plain data, the way `copyOnly` writes it, and stays on the clipboard. The user's old clipboard is not restored in that case. The session marker is left off, so the next paste saves the text as the user's clipboard instead of dropping it and leaving the clipboard empty.
- A quit during the wait (`NSApplication.willTerminateNotification`) and a failed ⌘V post do the same, so the clipboard never points at a provider that has gone.
- `pasteboardFinishedWithDataProvider` (another copy replaced ours) ends the wait at once. The guard then skips the restore.
- `copyOnly` is unchanged. `PasteInserter` gained an internal init that takes a pasteboard and stubs for the posting grant and ⌘V. The public `init()` passes `.general`, `KeystrokeAccess.mayPost` and the real ⌘V.

## Threading

- AppKit calls the provider on the main thread: another app's read reaches VoiceiQ through the main run loop. `PasteInserter` is `@MainActor`, but its restore task waits suspended in `await`, never blocked, so the main thread stays free to answer the read. The provider uses only an immutable string and an `AsyncStream` continuation, which is thread-safe, so it doesn't depend on which thread calls it.
- The wait races the first provider event against a sleep to the deadline in a task group. The children run off the main actor, and the group cancels the loser.
- The quit observer runs synchronously on the main thread (`queue: nil`, `MainActor.assumeIsolated`), so the text is written out before the process exits.

## Tests (to run on the Mac mini)

In `VoiceIQCore/Tests/VoiceIQCoreTests/PasteInserterTests.swift`, on a uniquely named pasteboard with ⌘V stubbed:

- `testLateReaderGetsTheDictationThenTheClipboardComesBack`: the clipboard holds "old", the paste is "new", and a reader reads `.string` at 1.3 s. It must get "new", and the clipboard must then hold "old". On the old code the restore ran at 1.0 s, so the reader got "old".
- `testUnreadPasteStaysOnTheClipboardAsText`: nothing reads the paste. After about 2 s, `changeCount` has moved because the text was rewritten, the clipboard holds "new", and the next snapshot saves it.

```
swift test --package-path VoiceIQCore --filter PasteInserterTests
```

## Verification still needed

Nothing was compiled or run. The orb is Linux, so all of it waits for the Mac mini:

- `swift test --package-path VoiceIQCore --filter PasteInserterTests`, then the full `swift test --package-path VoiceIQCore` and the VoiceIQ scheme build.
- Manual check on a signed, notarized build. Copy some text, then dictate into a slow app such as Windows App or another remote desktop client, or a busy Electron app (Slack, VS Code). Confirm that the dictation arrives, not the old clipboard. Confirm that about 1 s later ⌘V pastes the old clipboard again. Then dictate with no text field focused (Finder) and confirm that after about 2 s ⌘V pastes the dictation.

## Risks

- A paste that nothing reads, such as a ⌘V that lands nowhere, now replaces the user's clipboard with the dictation instead of restoring it. This is the intended trade-off.
- An early reader, such as a clipboard manager that ignores the transient marker or Universal Clipboard, counts as the read. The restore then runs at 1 s, which is the old behaviour.
- While VoiceiQ's main thread is busy or tracking a menu, an app's read waits for it, so that app's paste can stall. Before this change, the app got the wrong text instead. Hex also offers the text lazily only when the main run loop is in its default mode, and stops waiting once the mode changes. That was not ported.
- `finishPendingRestore`, and with it the next dictation's insert, can now wait up to about 2.3 s instead of 1 s. That happens only when the previous paste was read late or not at all.
- A crash or `_exit` during the wait leaves `.string` with no provider, so the clipboard reads as empty, as in Hex.
