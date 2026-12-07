# Keyboard: Hex sync to 7b1d4281 (2026-12-07)

## Why

`scripts/sync-hex-keyboard.sh --check` listed 15 Hex iOS keyboard commits
since `5a9d956c` (65 files, +6013 / -2188). They keep the keys' state when a
host echoes their own typing, cut the extension's memory and main-thread
work, move strip suggestions off the main thread, learn words you type that
no dictionary knows, add an English typing policy that cuts false
autocorrections, and turn Adaptive touch on by default. Two Labs features
come with them, both off.

## What changed, per Hex commit

`HEX_CACHE=/tmp/up/hex scripts/sync-hex-keyboard.sh 7b1d428187f2…`. 18 new
Swift files, all inside `FullKeyboard`, which the manifest maps whole and
`project.yml` compiles by folder: `Autocorrect/AutocorrectEngine+{NeuralLM,OwnWords,SureFixes,TokenPolicy}.swift`,
`Autocorrect/LearnedWordsStore.swift`, `CompactValidWords.swift`,
`Engine/FullKeyboardEngine+{LogFeatures,NeuralLM,OwnWords}.swift`,
`Engine/SuggestionWorker.swift`, `KeyboardLayout+{NumberRow,Split}.swift`,
`NeuralLM/{KeyboardNeuralLM,TypingLMScoring,TypingLMTokenizer}.swift`,
`TypingDecoder+{NeuralLM,Policy}.swift` and `TypingLMModelStore.swift`. One
new resource, `en.names` (below). Nine patches needed changes; ten apply as
they were.

- `beb36c827` (Undo dictation centred; strip Hex mark size): the Hex mark
  is hidden (`0001`); Undo dictation is centred on the keyboard.
- `6ee8d3b1c`: two spaces after a closing mark (`)`, `]`, `”`, `’`, `"`,
  `'`) type ". ", and the Paste chip no longer offers a copied file's path.
- `7c3fc7f6b`: the space-bar language swipe needs 40 pt (VoiceiQ has one
  language, so no swipe switches anything); a Settings › Keyboard ›
  Animate suggestions switch, on by default. VoiceiQ has no switch for it, so
  the strip keeps animating (and fades under Reduce Motion, as before).
- `ef7eb8681`: the split keyboard's builder moved to `KeyboardLayout+Split.swift`
  (code shape only). `0001`'s split-keyboard hunk moved with it.
- `401ed345f` (internal drills, previewed drops): only typing-log fields
  reach the keyboard. The research log store is behind `#if HEX_RESEARCH`,
  which VoiceiQ never sets; Record typing logs stays off in VoiceiQ
  (`KeyboardViewModel.isLoggingTyping` is false). Nothing is exposed.
- `ce5b63491` (host echoes): one shadow of Hex's own edits
  (`HostShadowText`) replaces the old expected-context record, so a host's
  late `textDidChange` no longer wipes the word's taps, the previous-word
  repair, space merges, double-space periods or Shift. Word boundaries now
  read `typingContext` (what Hex typed while a lagging host catches up)
  instead of `textBefore`. Also: border cushion 12.5 pt, strip touch guard
  only on the bottom 8 pt rim for 0.12 s, mid-word thumb rolls never become
  two-letter swipes, and English contraction typos fall through to
  `UITextChecker`.
- `5e4a12aee` (runtime and memory): one cached App Group defaults handle
  (`KeyboardBridge.sharedDefaults`, glue below), no journal snapshot copies
  on polling, batched layout rebuilds, dirty-rect key redraws, a rewritten
  strip (`KeyboardStripView` slots are now `UILabel` buttons, not drawn
  glyphs), `KeyboardKeyPlaneView.purgeCaches()` on a memory warning. The
  Parakeet, live typing and Bluetooth parts are in code VoiceiQ doesn't sync.
- `c81acad33`: a word kept over an autocorrection is learned on the first
  keep (was the second); strip suggestions are worked out on a serial queue
  (`SuggestionWorker`), space still decides synchronously; spatial
  autocorrect reads per-key tap spreads from `en.hxkg` when it is there (it
  isn't in VoiceiQ); Polish's compact word list (not shipped).
  `never-suggest.tsv` grows from 11,534 to 17,185 bytes.
- `1f66cc796` (English typing policy, "71% fewer clean false
  autocorrects"): technical tokens and precise unknown names are left alone,
  a missed space before a shifted name is split, unknown name possessives
  get their apostrophe, and an
  ambiguous shifted neighbour of I waits for the next word. It reads
  `en.names` (new, added to `MANIFEST`).
- `204de0997`: with the number row on, the 123 page's band above the digits
  holds `[ ] { } # % ^ * + =`.
- `35d68e7f7`: Adaptive touch on until turned off, following Learn how I
  type when never set, and off without Full Access unless set by hand (see
  `0011` below: VoiceiQ keeps it always on). Learn how I type's own tap
  offsets now stay until an Adaptive touch profile is in use, which is what
  `0011`'s second hunk did; that hunk is now Hex's own code. Own words: a
  word no dictionary knows, typed whole on the keys, whose taps fit its
  letters, and that stands (the next word is finished right after it) in
  three keyboard sessions is learned (`LearnedWordsStore`, at most 10,000
  words / 256 KiB, counts on the way at most 300 and 60 days, in the App
  Group under `keyboard.learnedWords.*`). Only where Learn how I type may
  learn (`learning`: switch on, a field `TypingJournal.allows`, never secure);
  with it off nothing new is stored. A dictated word has no taps, so it is
  never staged. Also "teh/the"-style fixes before a slash and long
  misspellings typed as meant ("independant").
- `6aa58a83b` (Labs › Shift key targets): `experiments.adaptiveTouchHitTest`,
  off by default. Not exposed.
- `408b71943` (Labs › Smart context autocorrect): a 38M-parameter Core ML
  typing model behind `experiments.smartContextAutocorrect`, off by default.
  The model is not in the keyboard: Hex's app downloads it
  (`HexTypingLM-38M-v1-fp16.zip`, 69,548,524 bytes) into the App Group's
  `Library/Application Support/models/typing-lm-v1`, and the keyboard loads
  it from there only if the switch is on, the iPhone has 6 GB or more, and
  memory allows. VoiceiQ ships no downloader and no switch, so
  `TypingLMModelStore.installed()` is nil and nothing loads. The keyboard now
  links Core ML, Accelerate and Compression (autolinked by import).
- `0a3b5a9cf`: a larger Hex-key capsule (hidden in VoiceiQ), recording hit
  targets (Hex's recording panel never mounts in VoiceiQ), and Dvorak
  punctuation (VoiceiQ is QWERTY only). No height or slot width changes.
- `7b1d42818`: Smart context and Adaptive touch fields in typing logs, which
  are off in VoiceiQ.

## Patch changes

Applied in order on the pristine 7b1d4281 tree. Changed:

- `0001-voiceiq-keyboard`: the docked-iPad `buildPadKeys` call now passes
  `field` (Hex dropped `rowsField` there); the pad row's Hex key line now
  sits after `if !field.isNumberPad { … }`; the split keyboard's
  "Hex key beside space" hunk moved to `KeyboardLayout+Split.swift`;
  `HexWordList.bundled` now tries `validb` then `valid`, and the
  `VoiceIQKeyboard.appex` rename applies to its new form. Same intent.
- `0003-voiceiq-strip-row`: the middle truncation of a long word moved from
  the drawn glyph's paragraph style to the slot label's `lineBreakMode`.
- `0008-voiceiq-strip-fit`: the shrink-to-fit (down to 10 pt, 3 pt a side,
  measured each half point, cached per word and width) is ported into
  `SlotButton.layoutSubviews`, replacing Hex's single 15 pt fallback.
  `revertArrowSize` and `revertArrowGap` lose `private` so the two-up check
  (`twoUp`) can read them, as before. The other hunks (reserved ends, two-up
  halves, the row frame) apply unchanged.
- `0009-voiceiq-unfinished-words`: the space hunk lands before Hex's new
  "precise initial letter" check in `replacementOnSpace`.
- `0011-voiceiq-adaptive-touch-on`: `isEnabled` still returns true, and
  `isEnabled(fullAccess:)` now returns it too, so Adaptive touch also runs
  without Full Access (in memory, as before this sync). The
  `syncDecoderKeys` hunk is dropped: Hex's code does the same now.
- `0013-voiceiq-return-typed-words`: the tap-count gate reads
  `currentToken(in: typingContext)`, the text `finishWord` corrects, instead
  of `textBefore`, which can lag the keys while a host catches up.
- `0016-voiceiq-space-bar-types-at-once`: `holdsTypedSpace` and
  `holdSpaceAfterWord(spaceBar:)` removed from their new code (it reads
  `typingContext`); the held-space insert passes `field:` to
  `layerState.didInsert`, as Hex now does everywhere.
- `0017-voiceiq-return-learns-after-correction`: the typed token is read from
  `typingContext`, as Hex's return now reads it.
- `0019-voiceiq-micro-roll-without-readings`: ported onto Hex's new
  condition, `stroke.wasMidWord || words.first.map(isRareMicroRollWord) ?? true`;
  a mid-word roll already typed its letter in Hex.

Unchanged and still applying: 0002, 0004, 0005, 0006, 0007, 0010, 0012,
0014, 0015, 0018.

Intent checked against the new code:

- `0004` still gates every persisted keep: `suppressAndKeep` is the only
  caller of `recordExplicitKeep`. The new own-word learning goes through
  `ownWordEnded`, which requires `learning` (Learn how I type on, an allowed
  field) and a non-secure target, so it needs no patch.
- `0007`: own-word learning and the new journal paths go through
  `learning`, which calls `TypingJournal.allows`.
- `0014`: the tie-break in `repeatScore` stands; `unmatchedLoopCost` is gone
  upstream.

## Glue

- `KeyboardBridge.sharedDefaults` (`HexDictationStandIns.swift`): Hex's code
  now reads the App Group through one cached handle; same value as Hex's.
- `KeyboardParakeetBudget.requiredLimit` stand-in: only
  `TypingLMBudget.requiredLimit` (Smart context, off) reads it. Hex's value,
  131 MB.
- `TypingBridge` is unchanged. Hex's controller now also tells the typing
  model about memory warnings; that model never loads in VoiceiQ.
  `TypingBridge.disappeared` already closes the emoji panel and runs
  `handleMemoryWarning`, more than Hex's new `keyboardDidDisappear` does.
- `TypingSettingsCard`: Learn how I type's footnote now names the own words
  it learns ("words of your own you type on three separate occasions").
  Erase what it learned already removes every `keyboard.learnedWords.*`
  key, which includes the new `.pending` counts.

## Resources

| File | Size | In the keyboard |
|---|---|---|
| `en.names` | 236,102 bytes | Added (`MANIFEST`). English names' capital shares for the typing policy; memory-mapped by `HexWordList` on the first proper-name check, not at keyboard start |
| `en.hextm` | 3,594,473 bytes | Unchanged |
| `en.spellings` | 4,588 bytes | Unchanged |
| `never-suggest.tsv` | 17,185 bytes (was 11,534) | Updated |
| `en.valid` | 81,913 bytes | Still left out: English keeps `UITextChecker` |
| `en.hxkg` | 608 bytes | Still left out: swipes and now taps use the stock spreads |
| `HexTypingLM-38M-v1-fp16.zip` | 69,548,524 bytes | Not a Hex repo file; Hex's app downloads it. Not shipped, not downloaded |
| Other languages (`it`, `nb`, `pt`, `pl`) | — | Not in the manifest |

## Keyboard memory (for the memory budget check)

What this sync loads at keyboard start or keeps:

- `LearnedWordsStore` (created with `AutocorrectEngine`, at start) decodes
  the learned-word list (≤ 256 KiB JSON) and now also the pending counts
  (≤ 300 entries) from App Group defaults.
- `KeyboardNeuralLM.shared` is created by the first `syncSettings` (it calls
  `unload()` while Smart context is off): a lock and a serial queue, no
  model.
- Two `SuggestionWorker` serial queues per engine.
- `en.names` is mapped lazily (above); `never-suggest.tsv` is read at start
  as before, 5.6 KB larger.
- Less: `5e4a12aee` avoids journal snapshot copies and purges key-plane
  caches on a memory warning.

## Decisions

- Adaptive touch: always on, no switch (cyron). Hex's new rules (follow Learn
  how I type; off without Full Access) are patched out in `0011`; test below.
- Labs (Smart context autocorrect, Shift key targets, keyboard drills): off,
  not exposed. VoiceiQ has no switch for them and never calls
  `FullKeyboardSettings.applyLaunchArguments`, their only other writer. The
  Smart context model can't load: VoiceiQ doesn't download it.
- Own-word learning ships as Hex has it, under Learn how I type. It is a new
  thing the keyboard stores, so the footnote says so.
- `en.names` is added: it serves English, the only language VoiceiQ ships,
  and the policy it feeds runs whatever the file; without it name checks
  fall back to `UITextChecker`.
- `en.hxkg` stays out as in #258, though since `c81acad33` it also shapes tap
  decoding. A reviewer may want it in (608 bytes).

## Tests

`SpellingCaseTests`:

- `testDoubledLetterAlsoEarlierInTheWordGetsTheRepeatBonus`: `repeatScore`
  lost `unmatchedLoopCost`.
- `engine(_:)` builds `FullKeyboardEngine(suggestionExecution: .immediate, …)`:
  since `c81acad33` the strip is worked out on a queue, so tests that read
  `suggestions` right after a key (`testSpellingsWithInnerCapitalsSurviveASentenceStart`,
  `testPreviousWordRepairOfADictatedWord`) would see the previous strip.
  Hex's own tests do the same.
- New `testAdaptiveTouchIsOnWithoutFullAccessOrLearning`: with Learn how I
  type off and the Labs switch stored off, `AdaptiveTouchSettings` is on,
  with and without Full Access (`0011`).

## Docs

- `THIRD_PARTY_NOTICES.md`: Hex commit `7b1d4281`, `en.names` and its
  source (Google Books Ngram, CC BY 3.0).
- `docs/IOS.md` is not changed here: another branch has it open. To add
  there once that lands, as a "Since Hex `7b1d4281`" list: own-word learning
  under Learn how I type (three sessions, limits, erase); Adaptive touch also
  without Full Access; the English typing policy and `en.names`; the 123
  page's number-row symbols; double-space period after a closing mark; no
  Paste for a copied file; strip suggestions off the main thread; the Labs
  features left off and the Smart context model not shipped.

## Verification (Linux orb)

- Fresh sync with all 19 patches, exit 0; the result equals the committed
  tree.
- `swiftc -parse` (Swift 6.2.1, debian12) on the 66 changed or new Swift
  files and on all 138 Swift files under `iOS/Keyboard` plus
  `TypingSettingsCard.swift`: no errors. Syntax only.
- Every symbol VoiceiQ's Sources and Tests used from the old Hex tree is
  still declared in the new one, except `unmatchedLoopCost` (test updated);
  every member Hex now reads on a HexGlue stand-in is declared there.
- `git diff --check`: only blank context lines inside patch files (as
  before) and upstream's trailing blank line in `KeyboardLayout+Split.swift`.

Not run here: the Xcode build and `KeyboardTests`. The Mac mini runs them.

## Review follow-up: quoted words (Codex, PR #299)

Real, and from Hex (`ce5b63491`, `currentToken` in
`AutocorrectEngine+TokenPolicy.swift`): for a word in single quotes it now
leaves out the closing quote (`'teh'` gives `teh`, Hex's own unit test checks
`'hi'` → `hi`), so the token is no longer the end of the text before the
cursor. Every edit that replaces the token deletes `token.count` characters
backward. With smart quotes off, `'teh'` + space: `replacementOnSpace` gives
(`teh`, `the`) from the English fixes table, and `finishWord` deletes `eh'`
and types `the `: `'tthe `. Accepting `the` from the strip does the same, and
the emoji chip would. `'teh` (no closing quote) is fine: the token is the
end. Before this sync (`main`) the trailing quote was never part of a token,
so `'teh'` had no token and stayed as typed. Hex's tests type `'hi'` only as
a valid word (nothing to replace), so none catches it. With smart quotes on
the keys read `’` as `'` too, so it likely happens there as well (not run).

`0020-voiceiq-quoted-word-range.patch`, the smallest change that keeps the
quote:

- `AutocorrectEngine.currentTokenTail(in:)`: the closing quote after the
  token, else "".
- `finishWord` (space, return, closing marks) and `acceptSuggestion` delete
  the tail with the token and put it back after the replacement:
  `'teh'` + space → `'the' `.
- `rememberFinishedWord` doesn't keep a quoted word for the previous-word
  repair: its span (`rawWord`, the last `word.count` characters before the
  space) would be `he'`, so a later repair could rewrite the wrong
  characters. In Hex that holds for any quoted word, corrected or not.
- The emoji chip is not offered for a quoted word.

The correction record carries the quote too (second Codex comment on #299:
without it, Delete after `I said 'the' ` offered no revert, because
`AppliedCorrection.isAtEnd` wanted the text to end in `the`).
`AppliedCorrection.tail` holds the closing quote; `recordCorrection` anchors
on `the'`, `isAtEnd` and `prefixAnchor` read `corrected + tail`, and
`revertCorrection` deletes and puts back the quote with the word. Delete
after `I said 'the' ` leaves `I said 'the'` and offers `teh`, as `I said
the` does; taking it gives `I said 'teh'`. Test:
`SpellingCaseTests.testAQuotedWordIsCorrectedInsideItsQuotes`. To report to
Hex upstream.

## Review follow-up: Neon, PR #299 at 158ca3f4 (84)

1. Medium, `0020`: Backspace-retype undo re-corrected a quoted word.
   `I said 'teh'` + space → `I said 'the' `; five deletes to `I said '`;
   `teh'` + space corrected it again, because `consumeDismantledRetype` and
   `isDismantledRetype` compared the retyped `teh'` with `original` (`teh`)
   only. Both now go through `AppliedCorrection.isRetype`, which also takes
   `original + tail`, and `noteDeleteAcrossCorrection` allows
   `corrected + tail + 2` characters. Test
   `SpellingCaseTests.testRetypeUndoKeepsAQuotedWord`: the quoted case ends
   `I said 'teh' `; the unquoted control `I said teh ` and the case without a
   closing quote (`I said 'teh `, retyping `teh`) behave as before. Retyping
   `teh'` where there was no closing quote is not a retype (the record's tail
   is empty) and is corrected inside the new quotes.
2. Low, `0016`: the held-space insert in `typeSpace` now runs inside
   `withOwnEdit`, as `+SmartSpace.swift`'s do, so a host that calls
   `textDidChange` synchronously sees Hex's own edit. No other direct
   `target.insertText` or `deleteBackward` added by a VoiceiQ patch (0001 to
   0020) is outside `withOwnEdit`. Hex itself has some outside it
   (`DeleteWordSwipe`, `FullKeyboardView` 1360, `+FullAccess`, `+Hangul`,
   `+Selection` 340), left as upstream code.

## Review follow-up: deleting a selection (Codex, PR #299 at c940c48a)

Real, and Hex's own code (`ce5b63491`, `FullKeyboardEngine.deleteBackward`;
the same line is at 7b1d42818). Delete always records a host shadow with one
character gone (`rememberShadowDelete(before:count: 1)`), but with a
selection the host deletes the selection instead. Traced with `I said teh dog`,
`dog` selected: the shadow expects `I said teh`, reported `I said teh `; once
the selection is gone `hostIsBehind` sees the host still reporting the
shadow's `reported` text, so for 0.5 s `typingContext` reads `I said teh`.
Space then finishes `teh`, finds `the`, deletes three characters from the
real `I said teh ` and types `the `: `I said tthe `. Hex's tests delete a
selection only in `HangulComposerTests.testSelectionCommitsBeforeDelete`,
with nothing typed after, so none catches it.

`0021-voiceiq-selection-delete-shadow.patch`: with a non-empty
`selectedText`, Delete clears the shadow (`forgetTypingContext`) instead of
recording one, so the keys read the host's text. Test
`SpellingCaseTests.testDeletingASelectionLeavesTheWordBeforeIt` (the test
field now models a selection after the cursor: Delete and typing remove
it). To report to Hex upstream.

## Risks for KeyboardTests on the Mac mini

- Concurrency: `SuggestionWorker` and `KeyboardNeuralLM` use
  `@unchecked Sendable` and `nonisolated(unsafe)`; Swift 6 in this project
  may warn where Hex's build didn't.
- `SpellingCaseTests` expectations through new policy code: "We'll see"
  (previous-word repair, now via `HostShadowText`), "I said don't" at
  return, retype undo of "teh", and `Fitzgerald` from the lexicon (the
  proper-name policy now reads `en.names`, found through the app's embedded
  keyboard as `0001` patches it).
- `testSpaceGoesInAtOnceAnywhereInTheText`: `0016` was re-applied onto new
  held-space code; the pick-then-space cases are the ones to watch.
- Strip layout (`0003`, `0008`) moved from drawn glyphs to labels; only a
  device or simulator run shows the type size and middle truncation.
