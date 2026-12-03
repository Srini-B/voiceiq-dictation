# Keyboard: Hex sync to 5a9d956c (2026-12-03)

## Why

`scripts/sync-hex-keyboard.sh --check` listed eight Hex iOS keyboard commits
since `aba95a8f`. They repair the word before the one just typed from its
context, make swipes more accurate and faster to decode, make Adaptive touch
learn per thumb, and take typing-journal saves off the keystroke path.

## What changed, per Hex commit

`HEX_CACHE=/tmp/up/hex scripts/sync-hex-keyboard.sh 5a9d956c` (28 paths,
+1455 / -929 in the vendored tree). Five new files, all inside
`FullKeyboard`, which the manifest maps whole and `project.yml` compiles by
folder: `RetroactiveWordRepair.swift`, `AdaptiveTouchBias.swift`,
`SwipeDecoder+Kinematics.swift`, `TrackpadHaptics.swift` and
`CoreHapticsKeyTickDriver.swift`. All 14 patches apply unchanged.

- `dd50a9f2` (journal saves off keystrokes): `TypingJournal` writes at most
  once every 2 s on a utility queue and flushes synchronously on
  `flush()`/`save()`, on the host app resigning or backgrounding, and when
  Learn how I type is switched off. Hex's own keyboard controller also
  flushes on a memory warning; VoiceiQ's controller isn't synced, so
  `TypingBridge.handleMemoryWarning` now does it (glue).
- `ae737f38` (steadier haptics, Labs; haptics while the mic is warm): a
  Core Haptics key-tick driver behind `experiments.coreHapticsKeyTicks`, off
  by default. The audio-session fix is in Hex's app and its in-keyboard
  dictation, which VoiceiQ doesn't ship.
- `5b89a8b6` (iPhone Duo): `KeyboardLayout.stripHintBand` and
  `liveColumn` for the split keyboard's Full Access hint and live dictation
  panel. Both show only from the Hex key, which VoiceiQ hides
  (`0001-voiceiq-keyboard.patch`), so neither is reachable. No metric
  changes.
- `b174c41f` (vocabulary, per-key swipe spreads): a refreshed `en.hextm`
  (3,599,997 to 3,594,473 bytes) and two new files beside it,
  `en.valid` (an extra English word list, 81,913 bytes) and `en.hxkg` (per-key
  swipe Gaussians, 608 bytes). The manifest maps `TypingModel` file by file,
  so neither came in; a comment in `MANIFEST` now says they are left out on
  purpose. Without `en.valid` `HexWordList.bundled("en")` is nil, so
  English keeps `UITextChecker` alone (`AutocorrectEngine.useOwnWords`) and
  Adaptive touch checks words against `en.hextm` only. Without `en.hxkg`
  `SwipeDecoder.KeyGaussians.bundled("en")` is nil and the decoder uses the
  stock isotropic spreads, as for any non-QWERTY layout.
- `5f779675` (swipe accuracy and latency): stroke kinematics, a reworked
  candidate scan, `repeatBonus` renamed `repeatScore` with an
  `unmatchedLoopCost` (0 by default). VoiceiQ's
  `testDoubledLetterAlsoEarlierInTheWordGetsTheRepeatBonus` called the old
  name and is updated.
- `b9e7c48c` (previous-word repair): `RetroactiveWordRepair` replaces the
  old `FinishedWord` revision. At space or a closing mark it may rewrite
  the word before: the context swap of before (now also "were"/"we're"),
  or, from that word's own taps, a same-length substitution, a
  transposition or one omitted letter. Strict proxy gates (plain text
  field, not secure, no selection, unchanged text after the cursor, same
  document, under 5 s, exact match of the field's text), and protected
  words (kept, learned, Dictionary, mid-sentence capitals, typed
  apostrophes). The strip's left slot offers the two words back and one
  backspace undoes it; an undone pair is suppressed for the session, and
  the right slot offers to reapply it. `textDidChange` now keeps the
  finished word when the host merely echoes the keys' own text.
- `e1f334b4` (per-thumb Adaptive touch): a new bias model
  (`AdaptiveTouchBias.swift`) with left/right thumb zones, offsets clamped
  to ±0.22 × ±0.24 key, neighbours kept ≥ 0.75 key apart, learning only
  from words the model knows and nothing from reverted or backspaced
  words. A profile now needs 150 taps over 2 sessions (was 400 over 3). It
  is stored in the App Group as `adaptive-touch-v2.bin` (1,728 bytes); the
  v1 file in the keyboard's Application Support is deleted on first load,
  so every user's profile restarts once.
- `905e3f6d` (trackpad): a short pop when the space-bar trackpad latches
  (follows Full Access and Key haptics), and Labs boundary ticks behind
  `experiments.trackpadHaptics`, off by default.

The other 80 of the 88 commits in `aba95a8f..5a9d956c` touch nothing the
manifest copies (Mac, Windows, Linux, Android, meetings, site).

## Glue

- `TypingBridge.handleMemoryWarning` flushes the journal (see `dd50a9f2`).
- `TypingSettingsCard.resetTouchLearning` removes
  `adaptive-touch-v2.bin` from the App Group, as Hex's
  `AdaptiveTouchSettings.requestReset` does. `resetAt` already makes a
  keyboard drop the file when it next loads; removing it means Erase what it
  learned leaves nothing on disk.
- `SpellingCaseTests`: `repeatBonus` to `repeatScore(…, unmatchedLoopCost: 0)`.
- `MANIFEST`: comment only; the copied set is unchanged.

Checked and left alone:

- `project.yml` compiles `iOS/Keyboard/Hex` by folder, so the five new
  files are in the keyboard and `KeyboardTests` targets. `CoreHaptics` is
  autolinked by its import. Resources stay `en.hextm`, `en.spellings` and
  `emoji-index-en.txt` (plus `never-suggest.tsv`, already there and
  unchanged).
- No new `.hex` key path, no in-keyboard dictation entry point, no change
  to `KeyboardMetrics` or any height; `KeyboardLayout` only gained the two
  computed properties above.
- Strip patches: 0003 (`reservedStripEnds` in `stripBarFrame`), 0006
  (`onStripSuggestions`) and 0008 (strip fit) land on unchanged code. The
  hint band ignores the reserved ends on a split keyboard, but the hint
  can't show (no Hex key).
- Labs: `coreHapticsKeyTicks` and `trackpadHaptics` read the App Group,
  default off. VoiceiQ has no switch for them and never calls
  `FullKeyboardSettings.applyLaunchArguments`, the only other writer, so
  they stay off without a patch, like Hex's earlier Labs keys.

## Patch intent against the new code

All 14 patches apply unchanged; none needed regenerating.

- `0011-voiceiq-adaptive-touch-on`: `AdaptiveTouchSettings.isEnabled`
  still returns true, and the per-thumb model has no switch of its own.
  `AdaptiveTouch.offsets(for:)` still returns `[:]` until a context is in
  use, so the `syncDecoderKeys` hunk (Learn how I type's offsets until
  then) still applies. `perKeySpread` returns nil.
- `0004-voiceiq-learning-opt-out`: undoing a previous-word repair, by
  backspace or the strip, calls `retroactiveRepair.suppress`, which is
  session-only and never `suppressAndKeep`. The other keeps still go
  through `suppressAndKeep`, which 0004 gates.
- `0007-voiceiq-secure-journal`: every new journal write
  (`commitRetroactiveRevision`, `undoRetroactiveRepairIfNeeded`) goes
  through `learning`, which checks `TypingJournal.allows`. The deferred and
  lifecycle saves write only what was recorded through it, so nothing from
  a secure field can reach a later save. `canRewriteFinishedWord` also
  refuses secure fields itself.
- `0009-voiceiq-unfinished-words`: still in `replacementOnSpace` and the
  strip. The repair path doesn't complete starts: substitutions keep the
  length, transpositions need four letters, omissions five.
- `0013-voiceiq-return-typed-words`: `FinishedWord` moved to
  `RetroactiveWordRepair.swift` with the same `typed` and `taps`, so the
  return hunk compiles and still drops the previous word unless its taps
  cover its letters. With that, `evaluateRetroactiveRevision` never sees a
  dictated previous word at return. A dictated word has no taps, so the
  spatial candidates are always empty for it; only the context swap can
  touch it, and only at space or a closing mark. New since the sync:
  `textDidChange` keeps the finished word when the host echoes; 0013 drops
  it at return either way (new test below).
- `0014-voiceiq-retype-undo-and-double-letters`: `AutocorrectEngine.swift`
  is unchanged, so both `noteDeleteAcrossCorrection` fixes stand.
  `deleteBackward` now first tries `undoRetroactiveRepairIfNeeded`, which
  does nothing without a live repair, so erasing an ordinary correction
  still records the dismantle. The tie-break sits in `repeatScore`, the
  renamed function, unchanged.

### Decision: the previous-word repair on a dictated word at space

Kept as in Hex. A dictated word followed by a typed space and a typed word
can be changed at the next space ("Well" dictated, "see" typed: "We'll
see"). Before this sync it could be too (the old `AutocorrectEngine.revision`
path), with only the strip's revert. Now it is visible and undoable: the
field changes in place, the strip's left slot shows the two words as they
were, and one backspace restores them and suppresses that change for the
session. Any keystroke hides Hex's Undo dictation chip (`onEdit` calls
`hideUndo`), so the revert is what shows. Return can't make it
(0013), so Send never sends one unseen. If the edit window of
`DictationLearning` is still open it sees the change as it saw the old
revision; backspace puts the dictated word back before the window closes.

## Tests

`SpellingCaseTests.testPreviousWordRepairOfADictatedWord`:

- "Well" dictated, space, host echo (`textDidChange`), "see" typed, return:
  stays "Well see\n". Without 0013's drop the echo now keeps the finished
  word and return would give "We'll see".
- "Well" dictated, space, "see", space: "We'll see ", the strip's first
  suggestion is a `.revert` of "Well see", and one delete gives
  "Well see ".

## Docs

- `docs/IOS.md`: a "Since Hex `5a9d956c`" list (previous-word repair and
  the dictated-word decision, swipe, files left out, trackpad latch pop,
  journal saves, the Duo changes that don't apply); Adaptive touch per
  thumb, the 150-tap threshold, the App Group file, the one-time profile
  restart and erase; the memory-warning save; the new test.
- `THIRD_PARTY_NOTICES.md`: Hex commit `5a9d956c`.

## Verification (Linux orb)

- `swiftc -parse` (Swift 6.2.1, debian12) on the 29 changed or new Swift
  files, and on all 114 Swift files under `iOS/Keyboard` plus
  `TypingSettingsCard.swift`: no errors. Syntax only.
- Fresh sync, `HEX_CACHE=/tmp/up/hex scripts/sync-hex-keyboard.sh
  5a9d956c…`, exit 0 and 14 patches applied, in two scratch worktrees: at
  this branch's sync commit `git status --porcelain` is empty; at `7d6aaebc`
  (main) with that commit's `MANIFEST` and patches, the staged tree equals
  the sync commit's.

Not run here: the Xcode build and `KeyboardTests`. The Mac mini runs them.

## Review follow-ups (Neon, PR #258 at fec43e78, 93)

1. Fixed in `0015-voiceiq-adaptive-touch-backup.patch`.
   `AdaptiveTouch.write` set `isExcludedFromBackup` on the folder holding
   `adaptive-touch-v2.bin`. Since `e1f334b4` that folder is the App Group's
   root (`group.io.blue.voiceiq`), so the typing journal, logs and the
   shared defaults would have been left out of device backups. The patch
   drops the folder's flag and keeps the file's; the folder's creation,
   its file protection and the file's write are unchanged.
2. Fixed in glue. `TypingBridge.disappeared` saved Adaptive touch without
   waiting for its write queue, and `handleMemoryWarning` didn't save it.
   Both now call `saveLearning`: journal `flush()`, `AdaptiveTouch.current?.save()`,
   then `AdaptiveTouch.waitForWrites()` (`writer.sync {}`, Hex's own; the
   queue holds at most a few 1.7 KB writes, so the wait is short).
3. Fixed in the app. Erase what it learned wrote `typingJournal.erasedAt`
   as the raw time. It now writes `max(now.nextUp, previous.nextUp)`, as
   `TypingJournal.delete` does; the app target doesn't compile Hex's code,
   so it can't call it.

Skipped, to report to Hex as upstream issues, with no patch:

- `TypingJournal.enqueueSave`'s async write doesn't check `erasedAt` again
  on the write queue, so a write already queued when another process
  erases can put the erased journal back.
- `TypingJournal.writeSnapshot` sets no file protection and no backup
  exclusion on `typing-journal.json`, unlike `AdaptiveTouch.write`.
- `RetroactiveWordRepair.swift` (`commitRetroactiveRevision`, lines
  668–673): the `!isHostLagging` check after the deletes is dead. The
  context just remembered expects the corrected text, which isn't inserted
  yet, so `isHostLagging` is always true there and the length check never
  runs.

## Risks for KeyboardTests on the Mac mini

- The new context rules for "well" need the next word to gain at least
  1.35 nats after "we'll" over "well"; Hex's own tests have "Well see" → "We'll see", so
  the space controls should hold, but they now go through the new gates.
- `en.hextm` changed; the typed and swiped spellings in `SpellingCaseTests`
  ("chatgpt", "iphone", "airbnb") depend on it.
- Without `en.hxkg` VoiceiQ's English swipe differs from Hex's tuned
  decoder; Hex's swipe benchmarks don't describe VoiceiQ's.

**CI fix.** The first iOS build failed: `RetroactiveWordRepair` reads `LiveFieldTyping.privateContent`, and `LiveFieldTyping` is Hex's in-keyboard live dictation typing, which VoiceiQ doesn't sync. A stand-in in `iOS/Keyboard/Sources/HexGlue/HexDictationStandIns.swift` gives the same private-field list (password, new password, one-time code, card number). No patch was needed.
