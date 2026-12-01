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
None needed rebasing. Review added `0013-voiceiq-return-typed-words`
(below). I checked each for intent, not just for applying:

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
