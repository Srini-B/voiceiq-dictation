# Upstream watch, 1 Dec 2026

Reviewed Hex `6e50ad92..9ab706cd` (96 commits), FluidVoice `413fafde..69dd1b14` (3 commits, nothing relevant) and Blurt `264d0ccb..d850716a` (33 commits). The baselines are updated in `docs/upstream-watch.md`. The closed-source changelogs were not re-read this run.

## Built (one PR each, gated by a Fable 5.2 review, a Gemini 4 Neon review through agy, the Mac mini and CI)

- **#234: Hex keyboard sync, `f5819f4c` to `aba95a8f`.** All 12 VoiceiQ patches still apply. Review added two more:
  - 0013: return corrects only a word typed whole on the keys. Before this, return could rewrite the last word of a dictation unseen on Send, and dictation learning took the change as the user's fix.
  - 0014: three fixes in Hex's own code. The backspace-retype undo now works on a field's first word, where a real iPhone reports nil before the cursor; that undo survives a slip; and the swipe decoder's double-letter bonus applies when the letter also appears earlier in the word.
  - Fable 92. KeyboardTests passed on the Mac mini, 47/47.
- **#235: Dictionary lossy decode.** One bad entry no longer empties the list. The data is backed up once. An unknown `source` is kept as written. A missing tombstones map in the iCloud copy is tolerated. Fable 94. DictionaryImportTests passed on the Mac mini, 9/9.
- **#236: `#` opens only at a word start.** "C#" + "daily" now gets its space, and `"#` still joins. Taken from Blurt `a1a7b35` (MIT). Fable 93. DeliveryRouteTests and KeyboardTests passed on the Mac mini.
- **#237: clipboard snapshot skips the four file-promise types.** From Hex `e45e2a34` (MIT). Fable 93. PasteInserterTests passed on the Mac mini, 2/2.
- **#238: start tone waits for the mic's first audio.** Idea from Hex `a270d1a3`; no code was taken. The output mute now waits until the tone has played, and the lock sound is removed (it played on every dictation). Fable 91. StartToneMuteTests passed 7/7, the full VoiceIQCore suite passed 426 with 0 failures, and the app built under Swift 6.

## Routed

- **Writer and Dictionary owner:** Hex `8f8f9df4`. Apply a learned rewrite only after the same fix twice.
- **"Who spoke when in meetings":** Hex `a3476ecc`, `b6cddafa`, `a6597e8f`, `570f2605`, `4e1d8264` and `e45c5191`; Blurt `da297a3`; and `cleanTitle` from Blurt `e837dd8`.

## Skipped

- **Already in VoiceiQ:** Hex `6244a1b5`, `debb58d3` and `7a38d279`; Blurt `9a9c1df`.
- **Not applicable or intentional:**
  - Hex `9ab706cd`, the Cleanup v2 rules, and Hex `6db57136`.
  - Blurt `0aed014`, `21288ed` (⌘Esc cancel is intentional) and `3ae3546`, and the keyterms items.
- **Deferred until measured:** the back-to-back paste wait (Hex `e45e2a34`, part 2).
- **Open question:** whether ⌘V sent as two events reaches VMware, Parallels and Citrix clients. This needs a repro first.

## Follow-ups from the reviews (not done)

- Space right after a dictation can still autocorrect its last word, and dictation learning may read that as the user's fix. The same per-letter taps check that return uses would close it.
- Space and closing marks still revise a dictated word before a typed one ("Well see " becomes "We'll see "), and `DictationEditTracker` can't tell that from the user's fix. This behaviour is already on main. Moving the typed-whole check into `finishWord` for every ending would close it; the control in `testReturnLeavesADictationsLastWord` would then flip.
- docs/IOS.md (#234): the Caps Lock clause "a letter typed meanwhile commits it" is true for a held space only. A held delete is never committed, so Caps Lock stays on through shift.
- To report to Hex: `isMicroRoll` treats untimed strokes as micro-rolls (`>=`); `prefixAnchor` falls back to ""; and on a direct `replacementOnSpace` call `pronounCapital` runs before `consumeDismantledRetype`.
- The 0014 swipe tie-break has not been measured on a device. Swipe "pepper" and "paper" with and without a hold on p.
- #236: `#"` + text now gets a space, which affects Swift and Rust raw strings. A `#` glued to the word before it always takes a space ("PR# 42", "color:# fff"). That is the trade for C#, the same as Blurt makes.
- #235: skipping an entry or taking the backup is not logged. One unreadable tombstone date hides all remote tombstones. And a word this build can't read, then added again here, can disappear after a merge, but only across a real change to the entry format.
- #237: nobody has checked what a real Finder copy puts on the pasteboard. Check on the signed app in test mode that ⌘V still pastes a copied file after a dictation paste.
- #238, before the release that carries it: run manual checks 1, 2 and 5 from `2026-12-01-start-tone-first-audio.md` (added by #238) on the signed build. Record the `first buffer:` and `start tone:` values, check that the tone's tail isn't cut on AirPods, and check that no stray leading word appears on speakers.
