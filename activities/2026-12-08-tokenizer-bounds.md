# Keyboard: bounds checks in the typing model's tokenizer (2026-12-08)

## Why

The 0.13.0 release review (Neon, v0.12.1 → main 169b76bd) rated this Low:
`TypingLMTokenizer` (Hex's, `iOS/Keyboard/Hex/FullKeyboard/NeuralLM`) reads
its table (`tokenizer.hxtk`, written by the app into the App Group) in
place, and trusts the ids in it. `bytes(of:)` reads the offsets of any id it
is given, and the sorted index, the byte table and the merge table hand it
or the model ids that are never checked against the vocabulary. A damaged
file could make the keyboard read past the mapped table and crash, or give
Core ML an id outside its embedding.

## Reproduced

`KeyboardTests/TypingLMTokenizerTests.testADamagedTableNeverGivesAnIdPastTheVocabulary`
builds a four-token table with `compile` and damages one part at a time:

- a merge whose result is id 104 (vocabulary 4): `encode("aab")` gave `[1, 104]`;
- the byte table's entry for `b` set to 104: `encode("ba")` gave `[104, 1]`;
- the sorted index's entries set to 0xFFFFFFF0: `encode("ab")` read offsets
  far past the table and the test host crashed (EXC_BAD_ACCESS, SIGBUS, in
  `bytes(of:)` from `index(of:)`, about 10 GB past the region).

Mac mini, 2026-12-08, on 184c53b4 with the file restored from 169b76bd:
exit 65, the two assertions above, then the crash. With the fix: KeyboardTests
108, 107 passed, 1 skipped (the opt-in real-model test), 0 failed. iOS and
Mac builds pass; CI green.

## Fix

`0026-voiceiq-tokenizer-bounds.patch`, a patch so a resync keeps it:
`bytes(of:)` returns nothing for an id outside the vocabulary; the index
search stops (not found) at such an id; the byte table leaves such a byte
out, as a missing one; a merge to such an id is no merge. An intact table
encodes exactly as before (`testAnIntactTableEncodes`). A fresh sync to
`0866310d` with all 25 patches reproduces the committed tree.

## Upstream report for Hex (draft, not filed)

> **TypingLMTokenizer trusts ids read from tokenizer.hxtk**
>
> `ios/HEXShared/FullKeyboard/NeuralLM/TypingLMTokenizer.swift` (at
> 0866310d) maps the table and validates its header and total size, but
> not the ids inside it. `bytes(of:)` loads `offsets[id]` and
> `offsets[id + 1]` for any id; `index(of:)` passes it ids from the sorted
> index; `encodePiece` appends ids from the byte table; and `merge` returns
> the merged id from the merge table, all without `id < vocabSize`. With a
> damaged or truncated-then-padded `tokenizer.hxtk` in the App Group, an
> index entry of 0xFFFFFFF0 makes `bytes(of:)` read gigabytes past the
> mapping and the keyboard crashes (EXC_BAD_ACCESS); a byte-table or merge entry past the
> vocabulary reaches Core ML as an out-of-range token id. Suggested fix:
> guard `id < vocabSize` in `bytes(of:)`, treat such an index entry as not
> found, drop such a byte as a missing one, and treat such a merge as none.
> VoiceiQ's patch and a test that builds a 4-token table with `compile`
> and damages each part:
> https://github.com/Srini-B/voiceiq-dictation/blob/main/iOS/Keyboard/Hex/patches/0026-voiceiq-tokenizer-bounds.patch
