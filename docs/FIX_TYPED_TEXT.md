# Fix typed text on Mac

Set **Settings › Dictation › Shortcuts › Fix typed text**. The shortcut starts unset. Press a letter with at least two of Control, Option and Shift, such as ⌃⌥F. Avoid your dictation key and other shortcuts. VoiceiQ reserves Command combinations for the system and your apps. Reset removes the shortcut.

VoiceiQ checks the letter on your current keyboard layout. If you switch layouts and that key becomes punctuation, the shortcut pauses until the key is a letter again. You can also record a different shortcut.

Click in a Mac text field or web editor and press the shortcut. VoiceiQ skips secure fields, fields over 20,000 UTF-16 units, and editors that don’t expose a verifiable text selection.

On macOS 27.3 or later, allow VoiceiQ in **System Settings › Privacy & Security › System & App Protection Override**. Restart VoiceiQ after granting access. Without this permission, VoiceiQ stops before selecting text or sending it to the writer.

Chrome may take a few seconds to expose the field. In Chromium browsers, VoiceiQ briefly copies multiline text to recover paragraph breaks that Accessibility leaves out. Clipboard managers can retain those copies. VoiceiQ checks the paragraphs again before pasting. If it can’t match the corrected lines to the original ones, it leaves the field alone.

If Universal Clipboard brought your current copy from another device, VoiceiQ skips the browser copy so it won’t erase that text. To retry, copy something on this Mac first.

VoiceiQ processes the entire field, even if you selected part of it. When writing is on, the configured writer receives the text. If you change the text or switch fields while the writer works, VoiceiQ skips the paste.

With writing off, VoiceiQ tidies the text locally. With writing on, a failed, truncated or rejected answer leaves your text alone. Press **⌘Esc** to cancel before the paste. Starting a dictation, a meeting or Paste last also cancels a pending correction.

Press **⌘Z** in the app to undo the paste. The app must support undo. VoiceiQ preserves text, not rich formatting. It treats Windows line endings (CRLF) as single breaks and keeps blank lines. For multiline web fields it offers both plain text and HTML with explicit line breaks so editors don’t turn each line break into a new paragraph.

If the field still shows the original text after two seconds, VoiceiQ shows **Waiting for the paste…**. It waits up to two more seconds. After sending the paste, VoiceiQ reports failure only if it can still see the unchanged text. If you switch fields, check the original before trying again. VoiceiQ restores your clipboard unless you copied something else.
