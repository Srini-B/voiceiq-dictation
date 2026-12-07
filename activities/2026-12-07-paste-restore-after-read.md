# 2026-12-07: Restore the clipboard only after the app reads the paste

## Why

`PasteInserter` wrote the dictation to the clipboard, posted ⌘V and put the user's old clipboard back after a fixed 1 s. An app that reads the paste later than that, such as a busy Electron app or a remote desktop client, got the old clipboard and pasted the wrong text. Nothing caught it. PasteCheck can't read most of those fields, and where it can, the wrong text still counts as a change in the field.

Hex fixed the same bug in `b494462ca` ("macOS: restore the clipboard only after the app reads the paste", MIT, github.com/anomalyco/hex). This change follows its approach, rewritten in Swift (credit in THIRD_PARTY_NOTICES.md).

## Change

- The paste item still carries the session marker and the transient and auto-generated markers as data. `.string` is now only promised through an `NSPasteboardItemDataProvider` (`LazyText`). The pasteboard asks it for the text when an app reads the clipboard, and that request is the read signal.
- After a read, the snapshot comes back at whichever is later: 1 s after ⌘V (`restoreDelay`, as before) or 0.25 s after the read. The 1 s floor stays because a clipboard manager that ignores the transient marker may read before the target app, and the floor keeps that case no worse than before. The `changeCount` and session-marker guard is unchanged.
- If nothing reads the text within 2 s of ⌘V (`readDeadline`), the text is written out as plain data, the way `copyOnly` writes it, and stays on the clipboard. The user's old clipboard is not restored in that case. The session marker is left off, so the next paste saves the text as the user's clipboard instead of dropping it and leaving the clipboard empty.
- A quit (`NSApplication.willTerminateNotification`) while the text is promised and unread does the same, so the clipboard never points at a provider that has gone. A quit after the read, or during any other paste's wait, restores the user's clipboard at once. A failed ⌘V post leaves a dictation's text on the clipboard, as before, and puts a draft's clipboard back at once.
- `pasteboardFinishedWithDataProvider` (another copy replaced ours) ends the wait at once. The guard then skips the restore.
- **Only while reads can be served** (Hex's `reads_can_be_served`). The text is offered lazily only when VoiceiQ's main run loop is in its default mode at paste time (`CFRunLoopCopyCurrentMode(CFRunLoopGetMain()) == .defaultMode`), not tracking a menu or running a modal. Otherwise it is written as plain data and the old fixed 1 s restore applies. During the wait, the mode is rechecked every 50 ms. If it leaves default mode, the text is written out as data straight away, with the markers kept, and the paste ends on the old fixed timer. Hex keeps the dictation in that case; VoiceiQ restores, so a menu opening never costs the clipboard.
- **Only for dictations, not field drafts.** `PasteInserter.paste(_:waitsForRead:)` takes the choice from its caller. `InsertionCoordinator.paste(_:)`, used only by `FieldDraft`'s swap, passes false. `insertReportingTier` passes `announcesMiss`, which is false only for `FieldDraft.show`. A draft's paste keeps today's behaviour: a concrete write, the old clipboard back on the fixed 1 s timer, and the draft never left on the clipboard (on a failed post too).
- `copyOnly` is unchanged. `PasteInserter` gained an internal init that takes a pasteboard and stubs for the posting grant, the run-loop check and ⌘V. The public `init()` passes `.general`, `KeystrokeAccess.mayPost`, `mainLoopServesReads()` and the real ⌘V.

## Threading

- AppKit calls the provider on the main thread: another app's read reaches VoiceiQ through the main run loop. `PasteInserter` is `@MainActor`, but its restore task waits suspended in `await`, never blocked, so the main thread stays free to answer the read. The provider uses only an immutable string and an `AsyncStream` continuation, which is thread-safe, so it doesn't depend on which thread calls it.
- The wait races the first provider event, a sleep to the deadline and the 50 ms run-loop-mode poll in a task group. The children run off the main actor, and the group cancels the rest. `CFRunLoopCopyCurrentMode` on the main run loop is safe from any thread. The main actor still runs while a menu is tracking (the main queue is drained in common modes), so the write-out happens at once.
- The provider reports the read before it supplies the text. Supplying the last promised type can call `pasteboardFinishedWithDataProvider` from inside `setString`, which finishes the stream, so a read yielded afterwards was dropped. CI caught this on PR #302: the late-read test's read took 0.6 ms with `changeCount` unchanged, yet the paste settled 2 ms later as unread and kept the dictation on the clipboard instead of restoring it.
- The quit observer runs synchronously on the main thread (`queue: nil`, `MainActor.assumeIsolated`), so the text is written out before the process exits.

## Tests (to run on the Mac mini)

In `VoiceIQCore/Tests/VoiceIQCoreTests/PasteInserterTests.swift`, on a uniquely named pasteboard with ⌘V stubbed:

- `testLateReaderGetsTheDictationThenTheClipboardComesBack`: the clipboard holds "old", the paste is "new", and a reader reads `.string` at 1.3 s. It must get "new", and the clipboard must then hold "old". On the old code the restore ran at 1.0 s, so the reader got "old".
- `testUnreadPasteStaysOnTheClipboardAsText`: nothing reads the paste. After about 2 s, `changeCount` has moved because the text was rewritten, the clipboard holds "new", and the next snapshot saves it.

- `testUnreadDraftPasteGivesTheClipboardBack`: a draft paste (`waitsForRead: false`) that nothing reads. The clipboard is "old" again in under 1.5 s.
- `testPasteWhileReadsCantBeServedRestoresOnTheTimer`: a dictation paste while reads can't be served. The clipboard is "old" again in under 1.5 s.
- `testReadsStoppingMidWaitWritesTheTextOutAndRestoresOnTheTimer`: reads stop being servable 0.3 s into the wait. By 0.6 s `changeCount` has moved and a read gets "new"; then the clipboard comes back to "old".

```
swift test --package-path VoiceIQCore --filter PasteInserterTests
```

## Verification still needed

Nothing was compiled or run. The orb is Linux, so all of it waits for the Mac mini:

- `swift test --package-path VoiceIQCore --filter PasteInserterTests`, then the full `swift test --package-path VoiceIQCore` and the VoiceIQ scheme build.
- Manual check on a signed, notarized build. Copy some text, then dictate into a slow app such as Windows App or another remote desktop client, or a busy Electron app (Slack, VS Code). Confirm that the dictation arrives, not the old clipboard. Confirm that about 1 s later ⌘V pastes the old clipboard again. Then dictate with no text field focused (Finder) and confirm that after about 2 s ⌘V pastes the dictation.

## Risks

- A dictation's paste that nothing reads, such as a ⌘V that lands nowhere, now replaces the user's clipboard with the dictation instead of restoring it. This is the intended trade-off, and the text on the clipboard is the existing "copied" fallback. Field drafts are excluded: their pastes keep the fixed restore.
- An early reader, such as a clipboard manager that ignores the transient marker or Universal Clipboard, counts as the read. The restore then runs at 1 s, which is the old behaviour.
- While VoiceiQ's main thread is plainly busy (not in another run-loop mode), an app's read waits for it, so that app's paste can stall. A menu or modal no longer causes this, because the run-loop check catches it. Before this change, the app got the wrong text instead.
- A main loop that stays out of default mode for 100 ms before 1 s gets the old fixed restore, so a reader later than 1 s then gets the old clipboard, as before this change.
- `finishPendingRestore`, and with it the next insert, can now wait up to about 2.4 s instead of 1.5 s. That happens only when the previous dictation paste was read late or not at all, or its field looked unchanged at 1.5 s.
- `testQuitAfterAReadGivesTheClipboardBack` and `testQuitBeforeAReadLeavesTheDictationAsData` post a real `willTerminateNotification` inside the test process. Nothing else in VoiceIQCore observes it, but framework observers in the test host see it too; AppKit, for one, fulfils the test pasteboard's outstanding promise.
- A crash or `_exit` during a lazy wait leaves `.string` with no provider, so the clipboard reads as empty, as in Hex.

## Review (Neon, 72 at c42e8194: 3 Medium, 2 Low)

- **Medium: a menu opening after 1 s restored at once.** When an unread lazy paste found the main loop out of default mode at or after the fixed restore time, it wrote the text out and restored straight away, so a reader at 1.4 s got the old clipboard. Now it leaves the dictation instead (as for an unread paste). Before 1 s it writes the text out and restores at the later of 1 s and 0.25 s after the write-out. Test: `testReadsStoppingAfterTheRestoreTimeLeaveTheDictation`.
- **Medium: a moment without a run-loop mode ended the wait.** `CFRunLoopCopyCurrentMode` on the main loop may return no mode between two passes. `mainLoopServesReads` now returns nil for that (unknown). The poll counts only a definite "not default" answer and ends the wait after two of them in a row (100 ms); unknown resets the count. At paste time, unknown means a plain write. The poll stays off the main thread: a hop to the main actor would wait exactly when the main thread is busy, which is the case being measured.
- **Medium: the miss check could fire before a late read.** PasteCheck's last read is at 1.5 s, but a lazily offered paste may be read until 2.0 s. A read at 1.7 s could follow a false "missed" notice whose copy replaced the clipboard the read was about to restore. `PasteCheck.watch` takes `laterReads`, and a dictation's paste (`announcesMiss`) adds one read at about 2.35 s (read deadline + 0.25 s + 0.1 s). Drafts and other callers keep 0.15/0.5/1.5 s. The coordinator's verdict, the miss notice and Return after paste wait up to 0.85 s longer, only when the field still looks unchanged at 1.5 s. No coordinator-level test: PasteCheck reads a real focused AX field. Manual check: in an Accessibility-readable app that pastes late (a busy Electron app), dictate and confirm no "didn't go in" notice appears and the old clipboard comes back.
- **Low: a quit during the restore wait after a read dropped the backup.** The `.read` case now releases the provider, and the quit observer restores the user's clipboard unless the wait still holds an unread provider, in which case it leaves the text. Whether the provider was asked can't decide it: AppKit itself asks for outstanding promises during termination (CI showed this on the first try, where a quit before any read restored the old clipboard). A read taken in the moment before a quit still leaves the text, as before this change. The observer now covers every paste, so a quit within 1 s of a plain-write paste restores too, instead of leaving a session-marked item the next launch's first paste would drop. Tests: `testQuitAfterAReadGivesTheClipboardBack`, `testQuitBeforeAReadLeavesTheDictationAsData`.
- **Low: a replaced paste was still waited for.** `writeOut` on a clipboard someone else replaced kept the paste pending, and the wait slept to 1 s before a restore that did nothing. Now it drops the paste (`dropPending`), and the wait returns at once.

