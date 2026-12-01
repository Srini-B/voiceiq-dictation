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

- `DictionaryEntry` reads an unknown `source` as `.manual` and keeps the
  raw string (`unknownSource`); its `encode(to:)` writes that string back,
  so a save on this build doesn't turn a newer build's value into
  "manual", which sync's equal-`updatedAt` tie-break (it compares the
  encoded JSON) could then spread to every device. Setting `source` clears
  it. Every other field is encoded as the synthesized encoder did. A
  missing or non-string `source` reads as `.manual`. The auto-rule
  migration is unchanged.
- `LossyDictionaryEntry` decodes one element and gives nil on failure.
  `DictionaryStore.entries()` and `DictionarySnapshot.init(from:)` decode
  through it, so only the bad entries are skipped.
- When `entries()` skips any entry, or the stored value isn't a list at
  all, it copies the raw bytes to the `dictionaryEntries.unreadable`
  default, only when that key is empty, before the next save replaces
  them. Saving is not blocked, so the Dictionary keeps working.
- `DictionarySnapshot` reads missing or unreadable tombstones as none
  instead of failing the whole iCloud copy.
- Documented in `docs/IOS.md` › Dictionary. Idea only, no Blurt code, so no
  THIRD_PARTY_NOTICES entry.
- Second commit after the Gemini 4 Neon review of PR #235: the backup of
  skipped entries, keeping the unknown `source`, lenient tombstones, the
  non-string `source`, and the tests for them.

## Verified

- `DictionaryImportTests` (VoiceIQCore): `testUnreadableEntryDoesNotWipeTheList`,
  `testSkippedEntriesAreBackedUp`, `testExistingBackupIsNeverOverwritten`,
  `testUnknownSourceIsWrittenBackAsRead`,
  `testSnapshotKeepsGoodEntriesWithoutTombstones`. CI runs them on macOS.
- On Linux (Swift 6.2.1, XCTest), the whole `DictionaryImportTests` class
  built against `DictionaryStore.swift` and `DictionarySnapshot` with small
  stubs (`.amp/in/orb-backup/dictcheck/run-xctest.sh`): 9 of 9 pass. With
  the sources of the first commit, the four new tests fail; with
  origin/main's, all five new tests fail.
- Encoding with sorted keys matches origin/main's synthesized encoder for
  manual, auto and source-less entries and for a snapshot.
