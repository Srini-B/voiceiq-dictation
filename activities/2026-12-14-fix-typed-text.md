# Fix typed text, 2026-12-14

Hex’s Typed Text shortcut inspired this action. VoiceiQ uses the existing writer and a single paste so the target app handles undo. The recorder now supports an unassigned shortcut. `FixTypedTextTests` covers reset, secure input and field roles.

On `5a74edd6`, the signed Mac app in test mode corrected synthetic text in TextEdit without a cloud call. ⌘Z restored the original, and Reset unbound the shortcut. The 0.18.0 rebase uses the mic key’s shared shortcut lookup and checks for conflicts on reset as well as recording.

On December 15, review caught two first-use problems. The shortcut now wakes Chromium on key-down and allows its accessibility tree to load. Dictation and corrections share one paste queue so a correction cannot take a snapshot of a pending dictation paste and lose the original clipboard.

Neon scored `ae74cc1d` 48/100 (214,103 tokens). The first pass predated the shared clipboard fix. The follow-up keeps the original draft on writer failure, cancels corrections when another job starts and requires the app and macOS to agree on the focused field. A delayed selection must match both the range and text before paste. The recorder rejects shortcuts that would start dictation, including a modifier shared with a bare dictation key.

An app that never read the paste could leave the entire corrected field on the clipboard indefinitely. VoiceiQ now shows a waiting notice after two seconds and restores the clipboard after at most two more seconds. A newer copy takes precedence.
