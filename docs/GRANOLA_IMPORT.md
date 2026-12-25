# Importing and exporting meetings

VoiceiQ imports every meeting in a Granola account from Granola's own
account export, and single meetings from Markdown or text files: notes
copied from Granola, or exported from Otter, Fireflies, Zoom, Google Meet or
VoiceiQ itself. The import needs no login and no audio. Both kinds of file
go through the same preview, the same updates on a later import, and the
same protection against duplicates; see
[Markdown notes](#markdown-notes) for how a file is read.

## Export all meetings

Choose **Meetings › Export Granola CSV…** below the list on Mac or
**Notes › ⋯ › Export Granola CSV…** on iPhone or iPad.
Choose **Export all meetings as Granola CSV…** and save the file somewhere private.
In the receiving app, choose **Import from Granola** and select the CSV directly.
No Granola account or ZIP is needed.

The CSV contains every local meeting, newest first, including imported meetings.
It uses the eight columns below. VoiceiQ uses the displayed title, a stable export UUID,
and the start time in UTC. It leaves the owner email blank and sets the workspace to `VoiceiQ`.
The summary includes sections, decisions, action items, participants and calendar invitees.
Typed notes stay separate. Speaker names appear in the transcript as text.
Granola has no fields for folders, audio, chat, duration or speaker timing.
An unfinished meeting with no text says “No notes or transcript yet.” Export again after it finishes.

VoiceiQ reads its own Markdown layout back into structured notes and keeps speaker labels even for a single turn.
VoiceiQ skips a copy when the original is already on this device. If you import before
the original syncs, the text copy has its own ID. Editing or deleting it won't change the recording.
If an older VoiceiQ version imported the CSV as Granola, import it again after updating to restore unedited notes and turns.
VoiceiQ prefixes spreadsheet-sensitive cells with an apostrophe, including cells that start with a tab,
carriage return or line feed. VoiceiQ removes that extra apostrophe on import.
Leading blank lines in a summary stay in the summary, even before text that looks like a heading.

[Muesli](https://github.com/Muesli-HQ/muesli/blob/main/native/MuesliNative/Sources/MuesliCore/GranolaImport.swift)
accepts 50 MB and 10,000 meetings. [Wispr Flow](https://docs.wisprflow.ai/articles/4484290718-import-your-past-meetings-from-granola-or-otter-into-notetaker)
accepts 50 MB and 5,000 rows, with limits per summary (256 KB), notes (2 MB) and transcript (8 MB).
For larger exports, split the CSV at **record** boundaries with a CSV reader and keep the header in each part.
Splitting at line breaks can cut a transcript in half.
Splitting cannot fix a field over its limit. Shorten that field in a copy of the CSV before importing the meeting.

## Import from Granola

1. In Granola, open **Settings › Profile** and click **Generate CSV**. Choose
   the workspaces to include. Granola emails a download link within a few
   hours; it is valid for 24 hours, and Granola allows one export a day.
2. Download the ZIP from the email.
3. In VoiceiQ, choose **Meetings › Import…** below the list on Mac or
   **Notes › ⋯ › Import meetings…** on iPhone or iPad, then **Import Granola CSV or ZIP…**.
4. Choose the ZIP. A single CSV taken out of the ZIP also works.
5. Check the preview, then click **Import N meetings**.

The preview shows how many meetings the export holds, how many are new (with
their date range and titles), how many changed in Granola and will be
updated, and how many will be skipped, with the reasons. The button reads
**Import N meetings**, **Update N meetings** or **Import N, update M**. With
nothing to import it reads **Nothing to import**, or **Done** when meetings
imported by 0.8.0 still need their baseline saved (see below); then it is
the only button, so the baselines are saved either way. After
the import, the same sheet shows how many meetings were new, updated and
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
  a section titled Summary, Overview, Quick recap, Recap or TL;DR becomes
  it; with neither, the summary reads "Imported from Granola." Each `#`
  heading, or a line that is all bold, starts a section of bullet items; a
  nested bullet (or a `◦` line) becomes an indented `◦` line of the item
  above it. A section titled like action items, next steps, to-dos or
  follow-ups becomes action items; one titled like decisions becomes
  decisions; one titled Notes or My notes becomes typed notes. Bold markers
  and checkboxes are removed.
- **Action item owners.** "Send the deck (Ada)" and "[Ada] Send the deck"
  are Ada's; "Send the deck (Ada · Friday)", as VoiceiQ's Export writes it,
  also has a deadline. A bold name on a line of its own among action items
  (Fireflies) owns the items under it. A word in brackets that isn't a name
  ("(optional)", "(Friday)") stays in the text, and a time after an item,
  "(00:04:12)", is dropped.
- **Typed notes.** Each line becomes an item under Notes.
- **Transcript.** Lines labelled `Me:` or `You:` are the note owner. Lines
  labelled `Them:`, `Speaker 2:` or `Speaker B:` are Speaker 1, 2 and so on, which can be
  named in Assign speakers. A person's name is that person: "Ada Lovelace:",
  "**Ada Lovelace** (00:00:05):", "[00:01:02] Ada:", WebVTT's `<v Ada>`,
  or Otter's "Ada Lovelace  0:03" on a line of its own with the words
  below. A name counts when the transcript gives it more than once, with a
  time on two or more lines, or when it is a listed participant, so
  "Remember: the deck" said once stays words. Times on a line of their own
  and WebVTT cue lines are dropped. Unlabelled lines continue the turn
  before, or form paragraphs under the speaker "Transcript".
- **Meeting.** Status done, `importedFrom` "Granola" (or the app a Markdown
  file came from), duration 0, no end time. Exports and the coding-agent
  Markdown show "Imported from Granola" where a recorded meeting shows its
  length.

The summary, owner and speaker rules above arrived with Markdown notes,
after VoiceiQ 0.11.0. A Granola meeting imported before then whose notes they read
differently, such as one with an Overview section, lists once as updated on
the next import, and only when its notes were not changed in VoiceiQ.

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

## Markdown notes

**Import Markdown, text or WebVTT…**, beside **Import Granola CSV or ZIP…**, takes one or
more `.md`, `.markdown`, `.mdown`, `.txt`, `.text` or `.vtt` files, or a ZIP of Markdown or
`.vtt` files (text files in a ZIP, such as a readme, are left out). Each file
is one meeting. The preview, the import and later imports work as above.

| Part | Where it is read from |
| --- | --- |
| Title | `title` in YAML front matter, else the first `#` heading, else a `Meeting Title:` line, else a first line followed by a date line (Otter), else the file name. "Meeting summary for …" (Zoom) and "… - Notes by Gemini" (Google Meet) are trimmed, and a date in the title ("Design review (11/20/2026)") is used as the date. |
| Date | A date that gives its year wins over one that doesn't, then in this order: `date` in front matter, a `Date:` line (with a `Time:` line), the line under the title ("Thu, 26 Nov 26", "November 26, 2026 at 11:50 AM", "Mon, Nov 30, 2026 10:00AM • 32:15", "11/26/2026"), the title, a `yyyy-MM-dd` in the file name, then the file's modification date. Zoom's "Nov 20, 2026 | 10:00 AM" keeps its time, and a zone written with the time ("10:00 AM GMT-05:00", "IST" for India) sets the moment. A date with no time is midnight on the device that imports it and shows no time: not under the title, in the meetings list, or in an export; one with no year is the latest one not after tomorrow. |
| Participants | `attendees` or `participants` in front matter, `Meeting participants:`, `Participants:` or `Attendees:` lines (or a list under them), Otter's `SPEAKERS`, Google Meet's `Invited …`. They are listed in the notes and suggested when naming speakers. |
| Notes | Everything else above the transcript, read as Granola's summary is (sections, decisions, action items with owners, typed notes). Header and footer lines (date, participants, links to the meeting, length) are taken out; a link line counts whether its address is bare, in `<…>` or a Markdown link (`Chat with meeting transcript: [link](https://…)`, `[Open in Granola](https://notes.granola.ai/…)`), with or without Granola's `---` above it. |
| Transcript | All of a `.vtt` file. Else lines under a heading or line that reads Transcript (`## Transcript`, `Transcript:`, `# 📖 Transcript`, "… - Transcript"), to the next heading of the same level. A file with no such heading that ends in speakers' lines (Otter's text, a WebVTT file) has its transcript found where those begin, when at least three turns are found, a quarter of the lines from there are speakers' lines, and no heading or list follows. |
| Source | "Imported from Granola", "Otter", "Fireflies", "Zoom" or "Google Meet", from the links and markers each app writes; otherwise "Markdown". |

**The same meeting again.** A file's meeting keeps one id on every import
and every device:

- Granola's Markdown links to the note (`notes.granola.ai/t/<uuid>…`); that
  UUID is the meeting's id.
- An `id` in front matter, an Otter (`otter.ai/u/…`) or Fireflies
  (`fireflies.ai/view/…`) link is hashed into the id.
- Otherwise the title and the date as written (day, and minute when given)
  are. The key is the text of the date, not the moment, so the same file
  imported in another time zone is the same meeting. Two meetings with the
  same title on the same day and no time are taken as one; the second
  updates the first. A file without a date is known by its title and file
  name.

So importing the same file again, from another folder or under another name,
changes nothing, and a newer version of it updates the meeting part by part,
keeping what was changed in VoiceiQ. A file with only the notes and another
with only the transcript of the same meeting (Zoom's summary and its `.vtt`)
make one meeting, in one import or across two: a file without a transcript
leaves the transcript alone, and one without notes leaves the notes alone.

A file is skipped, with the reason, when it has neither notes nor a
transcript or is not text. Choosing a single file that can't be imported
shows why instead of a preview.

## Code

- `VoiceIQCore/Sources/MeetingEngine/GranolaImport.swift` reads the export,
  maps rows to meetings, plans the import and runs it.
- `VoiceIQCore/Sources/MeetingEngine/MarkdownMeetingImport.swift` reads a
  Markdown or text file into the same meeting record: front matter, title,
  date, participants, transcript and id.
- `VoiceIQCore/Sources/MeetingEngine/MeetingImportMapping.swift` turns notes
  and transcripts from either into VoiceiQ's notes and transcript turns.
- `VoiceIQCore/Sources/MeetingEngine/MeetingFolderSync.swift` syncs the ids
  of deleted imports, beside the folder list.
- `VoiceIQCore/Sources/MeetingEngine/ZipArchive.swift` unzips stored and
  deflated entries with Apple's Compression framework, on macOS and iOS.
- `VoiceIQCore/Sources/MeetingEngine/MeetingFileSheet.swift` presents the file
  pickers, preview and results from both apps’ meeting lists.
- `VoiceIQCore/Tests/VoiceIQCoreTests/GranolaImportTests.swift` runs against a
  synthetic export written by `Fixtures/make_granola_export.py`, and
  `MarkdownImportTests.swift` against `Fixtures/markdown`, one made-up
  meeting in each app's layout. No real export or notes are committed.
