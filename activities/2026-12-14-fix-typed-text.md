# Fix typed text, 2026-12-14

Hex’s Typed Text shortcut inspired this action. VoiceiQ uses the existing writer and a single paste so the target app handles undo. The recorder now supports an unassigned shortcut. `FixTypedTextTests` covers reset, secure input and field roles.

On `5a74edd6`, the signed Mac app in test mode corrected synthetic text in TextEdit without a cloud call. ⌘Z restored the original, and Reset unbound the shortcut. The 0.18.0 rebase uses the mic key’s shared shortcut lookup and checks for conflicts on reset as well as recording.

On December 15, review caught two first-use problems. The shortcut now wakes Chromium on key-down and allows its accessibility tree to load. Dictation and corrections share one paste queue so a correction cannot take a snapshot of a pending dictation paste and lose the original clipboard.

Neon scored `ae74cc1d` 48/100 (214,103 tokens). The first pass predated the shared clipboard fix. The follow-up keeps the original draft on writer failure, cancels corrections when another job starts and requires the app and macOS to agree on the focused field. A delayed selection must match both the range and text before paste. The recorder rejects shortcuts that would start dictation, including a modifier shared with a bare dictation key.

An app that never read the paste could leave the entire corrected field on the clipboard indefinitely. VoiceiQ now shows a waiting notice after two seconds and restores the clipboard after at most two more seconds. A newer copy takes precedence.

Neon scored `95cb3a69` 82/100 (290,807 tokens). All nine earlier findings closed. In signed tests, TextEdit supported exact undo and clipboard restoration. Chrome with renderer accessibility enabled collapsed two newlines into one. The native-only revision refuses web fields and unknown ancestry before reading the draft. It keeps the writer and reports a failed paste only when the original text is still visible. Shortcut checks now use the same preferences as the binding and distinguish an invalid shortcut from a duplicate.

On December 15, work resumed on #416 after #424 added multiple dictation shortcuts. Fix typed text now checks each binding. On the Mac mini, a fresh Chrome 159 profile exposed focus after about 2.3 seconds with `AXEnhancedUserInterface` on. The probe restored the prior setting. WKWebView exposed focus without it.

In Chrome, two adjacent paragraphs read as one newline in `AXValue` and none in the selected text, even with text markers. Copy returned two. A blank paragraph with a break returned four on copy but only one in the selected text. The branch uses Accessibility offsets to select and browser copy to recover the breaks. It checks the text again before one undoable paste. WKWebView exposed the breaks directly. Both probes used synthetic pages. No Safari check ran.

On `a3499947`, the signed app left the copied field on the clipboard once in three Chrome textarea trials. A pasteboard clear can change the count before text arrives. The copy now waits for text and leaves unrelated copies alone. Chrome and WKWebView also inserted an extra empty paragraph between adjacent paragraphs. In the orb, Chromium kept the two original breaks and undid the paste when offered explicit HTML breaks alongside plain text. The web correction now escapes the text before adding breaks.

After the one-second copy deadline, the correction fails. The clipboard queue allows two more seconds for cleanup. It restores the snapshot for matching late text or the same still-empty board and leaves unrelated content alone.

On `1b48ccdf`, all three clipboard controls failed without the fixes and passed with them. The signed app restored the clipboard on six Chrome textarea corrections and on an unchanged field that needed only one copy. Chrome and WKWebView preserved native copied line counts and exact undo. The follow-up accepts CRLF writer answers and refuses to restore over a second clipboard owner even if the text matches.

On `9cdcebca`, Core and both builds passed. The signed app restored the clipboard after one unchanged Chrome copy and six textarea corrections. Three synthetic ⌘C probes also reset the HID timer, so it cannot identify physical input. The shortcut tap now counts untagged Command shortcuts and menu clicks. If the browser never writes, a matching first copy after that input wins. `NSPasteboard` cannot atomically compare and clear, so a change between the final check and clear remains possible.

Proposed release note: Assign **Fix typed text** in Settings › Dictation › Shortcuts to clean up a whole text field, including supported web editors. Press ⌘Z to undo in apps that support it.
