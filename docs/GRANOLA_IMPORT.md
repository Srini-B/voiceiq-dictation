# Importing meetings from Granola

VoiceiQ imports every meeting in a Granola account from Granola's own
account export. The import needs no Granola login and no audio.

## Using it

1. In Granola, open **Settings › Profile** and click **Generate CSV**. Choose
   the workspaces to include. Granola emails a download link within a few
   hours; it is valid for 24 hours, and Granola allows one export a day.
2. Download the ZIP from the email.
3. In VoiceiQ, open **Settings › Privacy & Storage** on the Mac, or
   **Settings › Privacy** on the iPhone and iPad, and click **Import from
   Granola…** under **Import meetings**.
4. Choose the ZIP. A single CSV taken out of the ZIP also works.
5. Check the preview, then click **Import N meetings**.

The preview shows how many meetings the export holds, how many are new (with
their date range and titles), how many changed in Granola and will be
updated, and how many will be skipped, with the reasons. The button reads
**Import N meetings**, **Update N meetings** or **Import N, update M**. With
nothing to import it reads **Nothing to import**, or **Done** when meetings
imported by 0.8.0 still need their baseline saved (see below); then it is
the only button, so the baselines are saved either way. After
the import, the same section shows how many meetings were new, updated and
skipped, and lists any it couldn't write, with the error.

Import the newest export whenever you like. Each import brings the meetings
that are new since the last one and Granola's changes to the ones already
imported, and leaves everything else as it is.

## What Granola's export contains

Granola documents the export at
<https://docs.granola.ai/help-center/sharing/exporting-notes>. It holds only
notes the user owns that have a summary; deleted notes and notes without a
summary are left out. The file layout below is not in Granola's docs. It
comes from two importers that read real exports: Muesli's October 2026
import notes (<https://github.com/Muesli-HQ/muesli/blob/main/docs/plans/granola-csv-import.md>)
and Wispr Flow's import guide.

The ZIP holds one or more UTF-8 CSV files with the same header row. Fields
use RFC 4180 quoting, so summaries and transcripts span lines.

| Column | Contents | In VoiceiQ |
| --- | --- | --- |
| `document_id` | The note's UUID | The meeting's id |
| `user_email` | The account owner | Not used (not an attendee) |
| `document_title` | Title | Title ("Untitled meeting" when empty) |
| `workspace_name` | Granola workspace | Not used |
| `document_created` | ISO 8601 creation time, UTC | Start date and time |
| `summary` | Granola's AI notes, Markdown | Summary, sections, decisions, action items |
| `notes` | What the user typed | Notes |
| `transcript` | Plain text, usually without speaker labels | Transcript |

The export has no audio, duration, end time, attendees, folders, or speaker
timestamps, so imported meetings have none. Granola has no other bulk export.

## How a row becomes a meeting

- **Identity.** The meeting's id is Granola's `document_id`, so the same note
  is the same meeting on every import and every device. A `document_id` that
  is not a UUID is hashed into one. A row without a `document_id` is known by
  its `document_created` time to the millisecond (`created:<ms>`, hashed),
  so a title changed in Granola updates the meeting instead of adding a
  second one. The export has no duration or attendees to add to that
  fingerprint. Two such rows from the same millisecond with different titles
  (a date with no time does this) are told apart: the later one keeps the
  title-based fingerprint VoiceiQ 0.8.0 used. A meeting 0.8.0 imported that
  way is still found, until its title changes in Granola; then the next
  import adds it again under the new fingerprint.
- **Summary.** Text before the first heading becomes the summary. With none,
  the summary reads "Imported from Granola." Each `#` heading, or a line that
  is all bold, starts a section of bullet items; a nested bullet becomes an
  indented `◦` line of the item above it. A section titled like action items, next steps, to-dos or
  follow-ups becomes action items; one titled like decisions becomes
  decisions. Bold markers and checkboxes are removed.
- **Typed notes.** Each line becomes an item under Notes.
- **Transcript.** Lines labelled `Me:` or `You:` are the note owner. Lines
  labelled `Them:` or `Speaker X:` are Speaker 1, 2 and so on, which can be
  named in Assign speakers. Unlabelled lines continue the turn before, or
  form paragraphs under the speaker "Transcript".
- **Meeting.** Status done, `importedFrom` "Granola", duration 0, no end time.
  Exports and the coding-agent Markdown show "Imported from Granola" where a
  recorded meeting shows its length.

Imported meetings are ordinary meetings. They list in Meetings, sync to the
user's other devices through iCloud, can be chatted with, and are readable by
coding agents through `list_meetings` and `get_meeting`. Redo notes writes new
notes from the transcript, replacing Granola's.

## Importing again

Every import compares each meeting in the export with the one already in
VoiceiQ, part by part. The parts are the title with the notes (summary,
sections, decisions, action items, typed notes), and the transcript.

- **New.** Not in VoiceiQ: imported.
- **Updated.** A part changed in Granola since the last import, and not in
  VoiceiQ since: Granola's version replaces it. A part changed in VoiceiQ,
  such as notes written again with Redo notes or a transcript turn edited
  by hand, keeps the user's version, even when Granola changed it too.
  A part Granola emptied (a transcript removed) is emptied here the same way.
  A file without the `summary` and `notes` columns, or without
  `transcript`, leaves that part of existing meetings alone.
  Naming a speaker other than yourself counts as changing the transcript:
  Granola's speakers are numbered by first appearance, so a newer
  transcript could put that name on someone else.
- **Skipped.** Nothing changed in Granola, or only parts the user changed in
  VoiceiQ. Importing the same export twice changes nothing.
- An update never touches the title given with Rename (`userTitle`), the
  meeting's folders, its speaker names or its chat.

To tell the two kinds of change apart, each imported meeting's `meta.json`
keeps `importBaseline`: SHA-256 digests of the title with the notes, and of
the transcript, as the last import wrote them or found them in Granola. A
part whose file still matches its digest was not changed in VoiceiQ. The
baseline syncs with the meeting. Meetings imported by 0.8.0 have none, so a
part of theirs that differs from the export is kept as it is; from then on
they update like the others.

## Deleted meetings and skipped rows

- A meeting deleted in VoiceiQ is not brought back by a later import on any
  of the user's devices. The ids of deleted imports are kept in
  `deleted-imports.json` beside the meeting folders and synced through the
  iCloud key-value store as `deletedImports.v1` (16 bytes an id, up to
  1,250 ids; past that, new deletions stay on the device that made them) by `MeetingFolderSync`. Ids are only ever added. A device that
  receives the meeting's deletion through meeting sync records the id too.
  A device that imports before either reaches it can bring the meeting back
  once.
- The export has no modification time, so importing an older export after a
  newer one puts back the older version of parts not changed in VoiceiQ.
- A row that appears twice in the export is imported once.
- Rows are skipped, with the reason shown, when their date cannot be read,
  they have no summary, notes or transcript, or they have the wrong number of
  columns. A CSV in the ZIP with other columns is skipped as a whole.
- The whole file is refused, with nothing imported, when it is not a ZIP or
  CSV, holds no Granola CSV, is damaged (a CRC check fails), is
  password-protected or ZIP64, or is over 512 MB.

## Code

- `VoiceIQCore/Sources/MeetingEngine/GranolaImport.swift` reads the export,
  maps rows to meetings, plans the import and runs it.
- `VoiceIQCore/Sources/MeetingEngine/MeetingFolderSync.swift` syncs the ids
  of deleted imports, beside the folder list.
- `VoiceIQCore/Sources/MeetingEngine/ZipArchive.swift` unzips stored and
  deflated entries with Apple's Compression framework, on macOS and iOS.
- `VoiceIQCore/Sources/MeetingEngine/GranolaImportSection.swift` is the
  Settings section both apps show.
- `VoiceIQCore/Tests/VoiceIQCoreTests/GranolaImportTests.swift` runs against a
  synthetic export written by `Fixtures/make_granola_export.py`. No real
  export is committed.
