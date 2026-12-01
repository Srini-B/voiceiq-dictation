# 2026-12-01: One unreadable Dictionary entry no longer wipes the Dictionary

## Why

Found in the upstream watch: Blurt's e837dd8 fixed the same pattern in its
TranscriptStore. `DictionaryStore.entries()` decoded the stored list as a
whole and returned `[]` when that failed, so one bad entry, such as a
`source` value written by a newer build, emptied the list, and the next
`add`, `learn` or `save` wrote the empty list back. The iCloud copy had the
same weakness: `DictionarySync` read an undecodable `dictionary.v1` as no
copy and replaced it with this device's.

## What changed

- `DictionaryEntry` reads an unknown `source` as `.manual` (as a missing
  one already was) and keeps the entry. The auto-rule migration is
  unchanged.
- `LossyDictionaryEntry` decodes one element and gives nil on failure.
  `DictionaryStore.entries()` and `DictionarySnapshot.init(from:)` decode
  through it, so only the bad entries are skipped.
- If the stored value isn't a list at all, `entries()` copies the raw bytes
  to the `dictionaryEntries.unreadable` default, only when that key is
  empty, before the next save replaces them. Saving is not blocked, so the
  Dictionary keeps working.
- Documented in `docs/IOS.md` › Dictionary. Idea only, no Blurt code, so no
  THIRD_PARTY_NOTICES entry.

## Verified

- New test `DictionaryImportTests.testUnreadableEntryDoesNotWipeTheList`
  (valid entry, `"source":"future"` entry, malformed object; both readable
  entries come back, and survive `add`). CI runs it on macOS.
- On Linux (Swift 6.2.1), `DictionaryStore.swift` and `DictionarySnapshot`
  compiled with stubs and a scratch driver: the test's scenario passes, the
  auto-rule migration still demotes, a non-array value is backed up once and
  the backup is not overwritten by a second bad value, and a snapshot with a
  bad entry decodes the rest and round-trips. The same driver against the
  old code fails the first check.
- `swiftc -parse` on `DictionarySync.swift` and the test file.
