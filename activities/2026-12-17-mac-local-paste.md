# Mac dictation and Universal Clipboard

The transient marker tells clipboard managers to skip text. It doesn't stop
Universal Clipboard. Following [Hex 2bf034f5](https://github.com/anomalyco/hex/commit/2bf034f5),
`PasteInserter` uses `.currentHostOnly` for the paste. VoiceiQ also applies
it when writing out a promise, leaving a manual paste, or restoring a
transient item. Ordinary local copies retain their usual sharing behavior.

Hex restores remote copies locally. VoiceiQ skips them as requested, before
reading any promised data. The regression test uses a private pasteboard
and checks that the target gets the dictation and the remote text stays unread
and off the clipboard afterward. It cannot verify Handoff on a second device.

CodeRabbit caught a separate use of the snapshot. A browser paragraph check
can issue Copy without ever pasting. It now declines to borrow a remote
clipboard before sending Copy. A second test checks that ownership stays put.
