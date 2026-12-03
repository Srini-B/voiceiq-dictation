# Keyboard: Hex sync to aba95a8f (2026-12-01)

## Why

VoiceiQ's iPhone keyboard is Hex's (MIT), vendored at `f5819f4c`.
`scripts/sync-hex-keyboard.sh --check` listed six keyboard commits since
then. Together they fix swipe and typing problems VoiceiQ users also hit:
double letters in swipes, thumb slides onto the space bar, return leaving a
typo uncorrected, and rare real words being corrected away. They also let
backspace and retyping undo an autocorrection.

## What changed, per Hex commit

`scripts/sync-hex-keyboard.sh aba95a8f9` (27 files, +1416 / -636 in the
vendored tree, two new files: `Autocorrect/AutocorrectEngine+Context.swift`
and `SwipeDecoder+Gesture.swift`, both inside `FullKeyboard`, which the
manifest already maps, so `MANIFEST` is unchanged). No new language model or
emoji index.

- `6f541b18` (App Store blockers, audio routes, Korean label, Cleanup v2.2):
  only its keyboard-file part is synced. It moves the emoji panel's, search
  field's and globe key's English labels to `String(localized:)`, which
  read the same in VoiceiQ's English-only keyboard. It also adds a Korean
  "한글" label for the letters key. VoiceiQ's keyboard is pinned to English,
  so the key still reads "ABC". The audio, Cleanup and App Store parts are
  in Hex's app, outside the manifest.
- `f5f73978` (row-2 space slides, return finishes words): a thumb that lands
  low on row 2 and slides down onto the space bar types a space, both
  before and after the touch becomes a swipe. The space bar takes half of
  the dead strip beside the emoji key. Keys hold through 4 pt of drift
  across their edge. A tap the next-letter odds moved to another key no
  longer teaches Learn how I type an offset, and learned offsets are
  capped at a quarter of a key. Return now applies the word's
  autocorrection or text replacement before the new line. "shed" offers
  "she'd". A quick two-key roll that spells a rare word types the letter
  it went down on. A space bar the finger has slid on doesn't start the
  trackpad. Caps Lock survives a shift press while another finger holds
  space or delete. The typing log records `gapHitFrame`.
- `c66679de` (swipe strokes across punctuation keys): a swipe that crosses
  a punctuation or digit key early keeps its stroke. Only a touch moved
  off the character keys loses it.
- `b6766c2c` (spatial autocorrect calibration, backspace-retype undo):
  - A valid word of four or more letters in the model's rare tail is scored
    no rarer than a valid word the model lacks. English inflections take
    their stem's score when the stem is commoner. Two near-tied rewrites of
    a valid word need 0.75 nats more margin.
  - Model completions go into the strip for starts of up to six letters,
    not just three.
  - Deleting an autocorrection back to where it began and retyping the
    original keeps it on space or return, and the journal records it as
    undone.
  - Context words ("its"/"it's") moved to `AutocorrectEngine+Context.swift`.
  - Double space no longer types a period in number, URL or similar fields.
  - `UITextChecker` validity is cached.
  - Hex's journal carries single-word dictation fixes into typing
    (`TypingLearning.dictationWords`).
- `08ab238c` (double-letter swipes, faster scan): a loop or a pause on a
  key counts toward a doubled letter ("too"/"to", "off"/"of"). The path
  takes iOS's coalesced touch samples. The decoder walks the memory-mapped
  model with a bitset in place of set lookups. Key pitch uses
  `characterWidth`.
- `aba95a8f`: the merge of the two branches above; no further changes.

## Patches

All twelve existing patches (0001–0012) apply unchanged to the new files.
None needed rebasing. Review added `0013-voiceiq-return-typed-words` and
`0014-voiceiq-retype-undo-and-double-letters` (below). I checked each for intent, not just for applying:

- `0011-voiceiq-adaptive-touch-on`: `AdaptiveTouch.swift` is unchanged
  upstream. `FullKeyboardEngine+Keys.swift` only gained functions at its
  end, so the `syncDecoderKeys` hunk (Learn how I type's offsets until
  Adaptive touch has a profile) lands as before. Those offsets are now
  capped at ±0.25 of a key upstream (`TypingDecoder.tapOffsets`), which
  this fallback uses too. Backspace-retype undo does not call
  `AdaptiveTouch.undone`. Deleting the space after a correction skips
  `AdaptiveTouchLabels.willDelete` (the strip can still revert it); the
  next delete, over the corrected word's last letter, finds no word being
  typed and calls `forget()`, dropping the word's pending taps, so the
  correction teaches Adaptive touch nothing. The retyped word is labelled as typed. Adaptive touch
  stays always on.
- `0009-voiceiq-unfinished-words`: its own guard keeps it to starts of one
  to three letters. Upstream's longer completions only fill the strip and
  never become what space applies.
- `0004-voiceiq-learning-opt-out`: backspace-retype undo keeps the word via
  `suppressAndKeep`, which this patch already gates, so with Learn how I
  type off the keep lasts the session only.
- `0007-voiceiq-secure-journal`: the new journal writes go through
  `FullKeyboardEngine.learning` (`TypingJournal.allows`). In a secure field
  autocorrection is off, so no correction is recorded and none can be
  undone.

## Review follow-ups (Fable, PR #234, 84)

1. MEDIUM, fixed. Since this sync, return ran `finishWord(ending: "")` on
   whatever word sat before the cursor. After a dictation the keys hold no
   taps for it, so the fix came from learned typos, context pairs, the
   two-letter fix or a `UITextChecker` guess, and a dictation's last word
   (often with no period after it) could be rewritten: sent unseen on
   Send, or read by `DictationLearning` as your fix on a newline return.
   New `0013-voiceiq-return-typed-words.patch`: return corrects the word
   only when `currentTokenTaps` is non-nil, every letter typed on these
   keys. A typed word still gets return's correction, bounded by
   `0009-voiceiq-unfinished-words` as on space (0009 sits inside
   `AutocorrectEngine.replacementOnSpace`, which `finishWord` calls for
   either key). Text replacements still apply at return, as at space.
   `SpellingCaseTests.testReturnLeavesADictationsLastWord`: "Thanks Saran"
   and "I dont" inserted as dictations stay as they are plus the new line;
   "dont" typed on the keys becomes "don't" at return.
2. LOW, fixed. docs/IOS.md named row 2 as a to l; it is the bottom letter
   row, z to m (`rowTwoSlideToSpace` checks `touch.key.row == 2`).
3. LOW, fixed. The Adaptive touch note above wrongly said deleting the
   space after a correction drops the word's taps; that delete skips
   `willDelete`, and the next one forgets.
4. With 0013 a dictated word is no longer changed at return. A word typed
   on the keys can still be corrected at return after `DictationLearning`'s
   edit window has closed, as in Hex: that is ordinary typing, not a fix to
   a dictation.

## Review follow-ups (Codex, PR #234 at 07ba4d15)

- `FullKeyboardEngine.swift:807`, fixed in 0013. `currentTokenTaps` is
  non-nil whenever every tap since the last text change came from a key,
  so "I dont" dictated, its "t" deleted and typed again, became "don't" at
  return. Return now also needs a tap for each letter of the token
  (`taps.count == currentToken(in: textBefore)?.filter(\.isLetter).count`).
  `tokenTaps` gets one entry per letter `insert` types, loses its last on a
  backspace over a letter, and is cleared by any other insert (including an
  apostrophe), a delete with none left, and text changed around the keys.
  So a dictated word with letters retyped has fewer taps than letters; a
  word typed whole still matches, and so does one typed, backspaced and
  retyped. A typed word with an apostrophe has taps only after it and
  isn't corrected at return. Space is unchanged. Test: the retyped case in
  `testReturnLeavesADictationsLastWord`.

## Review follow-ups (CodeRabbit, PR #234 at 48396f2e)

1. MAJOR, reachable, fixed in 0013. Dictate "Well", tap space, type
   "see", tap Send. Space after the dictation remembers "Well" as the
   finished word (`rememberFinishedWord`) with no taps, and typing "see"
   keeps it. 0013 checked only "see"'s taps, so return's `finishWord` ran
   its previous-word revision (`AutocorrectEngine.revision`, text only, no
   taps) and could send "We'll see" unseen. The merge path needs the
   finished word's taps, so it was not reachable. On return only, 0013 now
   drops `finishedWord` unless its own taps (`FinishedWord.taps`, kept per
   word) cover each of its letters. Space is unchanged. Test: in
   `testReturnLeavesADictationsLastWord`, dictated "Well" + typed "see"
   stays "Well see" at return. Two controls: the same with space gives
   "We'll see " (so the revision is really there), and "well see" typed
   whole still becomes "We'll see" at return.
2. Minor, docs fixed: Caps Lock survives shift only while the held space
   or delete is still uncommitted.
3. Minor, kept from Hex, no patch: if the host echoes the text before
   return (`textDidChange`), `tokenTaps` is cleared and return doesn't
   correct even a word typed whole. That fails safe (the word is left as
   typed).

## Review follow-ups (Neon, PR #234 at 321d489b)

Fixed in `0014-voiceiq-retype-undo-and-double-letters.patch`:

1. HIGH. `noteDeleteAcrossCorrection` guarded `let after = afterDelete`. On
   a real iPhone an empty field reports nil before the cursor, so erasing a
   field's first word's correction was never recorded and retyping it was
   corrected again. Both sides now read `?? ""`. Test:
   `SpellingCaseTests.testRetypeUndoOnAnEmptyFieldsFirstWord` ("teh" → "The",
   erased with a field reporting nil, retyped, stays "Teh").
2. MEDIUM. After the erase, a wrong letter typed (`isDismantledRetype` sets
   `dismantledTypedAny`) and deleted left `dismantledTypedAny` set, so the
   host's echo of the empty word (`hostDidChange`) called
   `forgetCorrection()`. The guard chain could not reset it: it returns
   unless the text before the delete is a start of `lastCorrection.corrected`,
   and "x" is not. A separate check before it: with `dismantledCorrection`
   set and the delete back at its anchor, reset `dismantledTypedAny` and
   return. First-time detection is unchanged, since `dismantledCorrection`
   is nil until it fires (`recordAppliedCorrection` clears it). Test:
   `testRetypeUndoSurvivesASlipBeforeTheRetype` ("teh" → "The", erased,
   "x" typed and deleted with `keys.textDidChange()` standing in for the
   host's echo after each, then "teh" retyped stays "Teh"). Without the
   reset the echo after the delete calls `forgetCorrection()` and the
   retype is corrected again.
3. MEDIUM. Confirmed by reading `SwipeDecoder.swift`: a word's vertices are
   its keys with consecutive repeats collapsed, and the repeat sets the
   mask bit of the collapsed vertex ("pepper": p e p e r, bit 2). The
   nearest-vertex search in `repeatBonus` used a strict `<`, so vertex 0
   (the same p centre) won the tie and the unmasked vertex gave no credit.
   A tie now goes to a masked vertex. Test:
   `testDoubledLetterAlsoEarlierInTheWordGetsTheRepeatBonus` calls
   `SwipeDecoder.repeatBonus` with "pepper"'s vertices and a site on p
   (6 with the fix, 0 without). There is no swipe-decode case: VoiceiQ's
   swipe driver (`SpellingCaseTests.swiped`) sends untimed straight paths,
   which make no repeat sites, and which competitor "pepper" beats only
   through this credit can't be told without running the model.

Skipped, to report to Hex as upstream issues, with no patch (unreachable or
harmless on the keyboard path):

- `isMicroRoll` uses `>=` for untimed strokes.
- `AppliedCorrection.prefixAnchor` falls back to "".
- `replacementOnSpace` checks `pronounCapital` before
  `consumeDismantledRetype` when called directly.
- A row-2 slide to space records a `b` tap sample in the journal at
  touch-down (CodeRabbit).
- A pending swipe's promotion checks only the stroke's endpoint, not the
  coalesced samples' excursion (CodeRabbit).
- The double-letter loop lookahead needs 5 points where 4 would do
  (CodeRabbit).
- The post-promotion row-2 space rescue (`rowTwoSpaceRescue`) doesn't
  require a low touchdown, as the pre-promotion one does (CodeRabbit).

## Glue

No glue changes. `KeyboardTextTarget` is unchanged. No Hex API that VoiceiQ's
sources or tests call was renamed or gained a required parameter.
`DoubleSpacePeriod.shouldReplace` gained `field:` with a default.
`index(ofCodes:)` is now generic over `Collection<UInt8>`. Some members
went from private to internal. `DictationLearning` and `EditController`
see the new edits as ordinary keyboard inserts and deletes.

Interaction with learning from dictation fixes (`DictationLearning`,
always on):

- Backspace-retype undo helps it. A dictated word that you fix by
  retyping, and that autocorrect then changes, can be deleted and typed
  again. Space keeps it, and the fix is learned.
- Return correcting the word before it: on a Send key, `TypingBridge`
  ends the edit window in `onReturnKey`, which Hex calls before that
  correction. On other return keys the window goes on and sees the
  corrected word, as it already did after space. Patch 0013 (below) keeps
  return from correcting a dictation's last word at all.
- `TypingLearning.dictationWords` reads Hex's journal dictation records
  (`TypingJournal.recordDictation`). VoiceiQ never writes them, because its
  fixes go to the Dictionary, which already reaches the keys as vocabulary,
  so the list stays empty. Nothing to neutralise.

Nothing upstream adds an in-keyboard recording path, a Hex key, extra height
or a setting needing UI, so nothing was neutralised.

## Docs

- `docs/IOS.md` Keyboard: a "Since Hex `aba95a8f`" list (double-letter
  swipes, punctuation-key strokes, row-2 space slides, return finishing a
  word, spatial autocorrect calibration, backspace-retype undo).
- Adaptive touch and dictation-learning notes for backspace-retype undo and
  `dictationWords`.
- THIRD_PARTY_NOTICES.md: Hex commit `aba95a8f`.

## Verification (Linux orb)

- `scripts/sync-hex-keyboard.sh aba95a8f9`: exit 0. All 12 patches apply.
  `UPSTREAM` records `aba95a8f9168…` (2026-11-30). A second run leaves
  the tree byte-identical (`git diff` empty after staging the first run).
- `git status` after the sync: only `iOS/Keyboard/Hex` (25 modified, 2 new,
  `UPSTREAM`).
- `swiftc -parse` (Swift 6.2.1 for Linux) over every Swift file in
  `iOS/Keyboard`: no errors. This is a syntax check only.
- Symbol check: every type and function the added Hex lines call is
  defined in `iOS/Keyboard` or is from the standard library or UIKit.
  Neither new file needs a Hex file outside the manifest.

Not run here: the Xcode build and `KeyboardTests`. CI and the Mac mini run
them.

## Risks for KeyboardTests on the Mac mini

- `SpellingCaseTests` types and swipes through the real model. The
  calibrated literal score and the near-tie margin could change a word
  near its threshold. Typed "hello"/"chatgpt"/"iphone" and the "airbnb"
  check (no auto-replace) are the likeliest to move. The swipe helper
  sends all samples at time 0. The new gesture code treats that as
  untimed. The micro-roll check (< 0.18 s) only applies to strokes
  across at most two letter keys, and none of these is one.
- The strip now fills with model completions for four to six letter starts.
  An assertion on exact strip contents for such a start could change.
  None in VoiceiQ's tests does.
