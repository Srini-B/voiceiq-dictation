# 2026-11-29: Importing a Granola export again

## Why

cyron asked what happens when the full Granola ZIP is imported a second time,
for example a newer export with the same meetings plus new ones. In 0.8.0:

- No duplicates. Meetings were matched by Granola's `document_id`, or by
  title plus creation time for a row without one.
- Meetings already in VoiceiQ were left exactly as they were, so VoiceiQ
  edits survived, but changes made in Granola since were silently ignored.
- A meeting deleted in VoiceiQ stayed deleted only on that device. Importing
  on another device brought it back.
- A row without a `document_id` that was renamed in Granola came in as a
  second meeting.

## What changed

- Each import now sorts the export into new, updated and skipped. An
  updated meeting takes Granola's title with notes, or transcript, only
  where that part changed in Granola and not in VoiceiQ since the last
  import. `meta.json` keeps `importBaseline` digests to tell the two apart.
  Rename titles, folders, speaker names and chats are never touched.
- The Settings section shows New, Updated and Skipped counts before and
  after the import, with the reasons for skipped meetings.
- Deleted imports sync as `deletedImports.v1` in the iCloud key-value store,
  beside the folder list, through `MeetingFolderSync`.
- A row without a `document_id` is known by its creation time to the
  millisecond. Meetings 0.8.0 imported under the old fingerprint are still
  matched.

## Review rounds

Codex and a Fable 5.2 review added, before merge:

- A part Granola emptied (a transcript removed) is emptied here too, so the
  baseline always describes Granola's version or the user's.
- A file without the summary and notes columns, or the transcript column,
  leaves that part of existing meetings alone.
- Naming a speaker other than yourself protects the transcript: the import
  numbers Granola's speakers by first appearance.
- A meeting deleted after the preview, or deleted on another device and
  received through meeting sync, is not brought back.
- An update cut short after its notes write is finished by the next import.
- Meetings imported by 0.8.0 save their baseline even when an export has
  nothing new; the preview then has one button.
- Deleted-import ids go up whenever this device has any; the cap is 20 KB
  (1,250 ids) so the key-value store stays within 1 MB.
- Rows without an id from the same millisecond with different titles stay
  two meetings.

Declined: a cross-device race for rows without a document_id that 0.8.0
imported; such rows don't occur in Granola's export.

## Verification

- 2786b21 on the Mac mini (Xcode 27): `swift test` passed with 0 failures;
  unsigned VoiceIQ and VoiceIQiOS (universal Simulator) builds succeeded.
  The Settings section was rendered in four states and checked.
- 1e7562d on the Mac mini: 388 tests, 1 failure, a test expecting a row for
  an unchanged meeting deleted after the preview, which `run` no longer
  reads; the expectation was corrected in the next commit. The one-button
  preview, the failure list and "Saving…" were rendered and checked.
- Merge is gated on GitHub CI (App build, iOS build, VoiceIQCore tests)
  passing on the PR's head commit.

## Decisions

- Meetings imported by 0.8.0 have no baseline. A part that differs from the
  export might be the user's edit, so it is kept, and the baseline starts
  from that import. Losing a user's edit was judged worse than missing one
  Granola change.
- Granola's export has no duration or attendees, so the fingerprint for a
  row without an id is the creation time alone.
- Deletions sync through key-value storage, not CloudKit records, because it
  needs no schema change and already carries the folder list.

See docs/GRANOLA_IMPORT.md for the behaviour in full.
