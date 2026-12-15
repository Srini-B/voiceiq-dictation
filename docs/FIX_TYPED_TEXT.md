# Fix typed text on Mac

Set **Settings › Dictation › Shortcuts › Fix typed text**. The shortcut starts unset. Press a letter with at least two of Control, Option and Shift, such as ⌃⌥F. Avoid your dictation key and other shortcuts. VoiceiQ reserves Command combinations for the system and your apps. Reset removes the shortcut.

Focus a native Mac text field, such as a TextEdit document, and press the shortcut. **Web fields aren’t supported yet**, including web editors embedded in Mac apps. VoiceiQ skips secure fields and fields over 20,000 UTF-16 units.

VoiceiQ processes the entire field, even if you selected part of it. When writing is on, the configured writer receives the text. If you change the text or switch fields while the writer works, VoiceiQ skips the paste.

With writing off, VoiceiQ tidies the text locally. With writing on, a failed, truncated or rejected answer leaves your text alone. Press **⌘Esc** to cancel before the paste. Starting a dictation, a meeting or Paste last also cancels a pending correction.

Press **⌘Z** in the app to undo the paste. The app must support undo. A plain-text paste can remove formatting.

If the field still shows the original text after two seconds, VoiceiQ shows **Waiting for the paste…**. It waits up to two more seconds. After sending the paste, VoiceiQ reports failure only if it can still see the unchanged text. If you switch fields, check the original before trying again. VoiceiQ restores your clipboard unless you copied something else.
