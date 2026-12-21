# Fix typed text follow-up, 2026-12-21

The deferred review of #435 found three cases where the shortcut did the wrong thing. VoiceiQ now checks posting permission before reading a field, selecting it or preparing writer input. The refusal tells people where to grant access without claiming it copied anything.

The editor keeps the original text for Accessibility offsets. It treats CRLF as one break when it checks browser paragraphs, lines up corrections and builds HTML. The shortcut uses the same keyboard layout as its label. Changing layouts can pause the shortcut without erasing the binding.

On the Mac mini, `swift test --package-path VoiceIQCore --filter 'FixTypedTextTests|PasteInserterTests|KeystrokeAccessTests'` failed eight assertions on `2791489b`. The old code prepared writer input without permission, lost blank lines, accepted a merged paragraph and offered no HTML for CRLF. It rejected AZERTY M and Dvorak V but accepted punctuation and an unknown key. All 42 tests passed on `3a3e8eb0`. The layout and permission inputs were synthetic.

Neon scored `d06fcb09` 94 and confirmed all three fixes. Its two new Lows prompted two changes. Corrections that leave every line alone now return the original string, so a change in line endings alone cannot trigger a paste. The shortcut engine now requires the main actor when it loads the keyboard layout.

The final review scored `f69a2add` 98. The new CRLF case failed before the fix and all 43 focused tests passed afterward. A synchronous off-main caller compiled before and failed isolation checks afterward. Call `ShortcutStore.set` for Fix typed text on the main thread, as the Settings recorder does. The layout lookup fails closed on other threads. The engine pairs a release with the press it accepted, even across a layout change.
