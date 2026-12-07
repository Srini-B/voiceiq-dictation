# Import meetings from Markdown notes

2026-12-07. Not released.

## Why

cyron (29 Nov) has meetings that other people recorded, each as a Markdown
file with the summary and transcript, and wants them in VoiceiQ with every
part in its place: title, date, notes, transcript. On 4 Dec he noted it must
work on the iPhone as well as the Mac.

## What changed

- **Import meetings** in Settings (Mac: Privacy & Storage; iPhone and iPad:
  Privacy) gains **Import Markdown notes…** beside **Import from Granola…**.
  It takes several `.md`, `.txt` or `.vtt` files, or a ZIP of them. The
  section is shared, so both apps have it.
- A file becomes the same record a Granola CSV row does, so the preview, the
  part-by-part update on a later import, deleted-meeting memory and iCloud
  sync are the Granola import's, unchanged.
- Layouts read: Granola's Markdown (the sample's structure: title, date line,
  sections, Next Steps with owners, footer with the note link, title, date
  and participants, `Transcript:` with Me/Them), Otter's text export,
  Fireflies, Zoom's AI summary and WebVTT transcript, Google Meet's Gemini
  notes and transcript, YAML front matter, and VoiceiQ's own Export.
- The shared mapping now also takes a Summary/Overview section as the
  summary, owners on action items, a Notes section as typed notes, named
  speakers and timed transcript lines, and participants.
- Identity: Granola's note link UUID, else a front-matter id or Otter or
  Fireflies link, else title and date as written. Re-importing the same
  file, or a copy under another name, changes nothing.

## Decisions

- Deterministic parsing on the device, no model call: nothing leaves the
  device, and the same file always gives the same meeting.
- A name counts as a speaker only when it repeats, comes with times, or is a
  listed participant, so a line like "Remember: …" in a transcript stays
  words.
- The meeting's key uses the date as written, not the moment, so the same
  file imported in another time zone is not a second meeting.
- Granola meetings imported earlier whose notes the new rules read
  differently list once as updated on the next import (only when unchanged
  in VoiceiQ). The baseline digests test still pins the CSV fixture.

## Verification

See the pull request for the Mac mini test run and the Neon review.

## Notes from the first round

- CI caught `static let` in the generic `GranolaImportSection`; now computed.
- A 10,000-turn transcript took over 45 s on Linux, almost all in building
  Swift regex literals on every line. Per-line checks are now character
  scans (`hasClock`, `isTime`), and patterns look only at a line's start;
  the same file now reads in about 3 s on the Linux orb.
- Picked files are read through `NSFileCoordinator` (upstream watch, Hex
  37959a415), so iCloud Drive files not yet downloaded and other file
  providers work, for Granola's export and Markdown alike. The iPhone
  Dictionary CSV import has the same gap and is left to the watch.

## Neon review, round 1 (62/100: 1 High, 9 Medium, 3 Low)

All thirteen fixed: a separator-only date line no longer crashes; picked
files other than ZIPs are read as text; a date with its year wins over a
yearless one; Zoom's "date | time" keeps the time; "# Title - Transcript"
files keep their title, date and header; a `.vtt` file is all transcript;
"Speaker A" is numbered again as before; participants are split before the
transcript search; header fields are only taken when their value fits (and
not when the label repeats, as "Host:" turns do); merging two files of one
meeting keeps participants and only changes the source when it merges;
"**Ada:**" lines are speakers; an empty parenthesis is no owner.

## iPhone simulator run (5e98c799)

Both fixture files imported on an iPhone 18 Pro simulator (iOS 27, sync off
in test mode, no iCloud): preview, report, each part in place, and a second
import of the same files found nothing new. Two follow-ups decided here:
a meeting whose file gives only the day no longer shows "12:00 AM"; the
note header keeps listing the voices heard ("You, Speaker 1"), as it does
for every meeting, since "Them" may be several people. The file's
participants are listed in the notes and offered when naming speakers.

## Neon review, round 2 (81/100: 3 Medium, 3 Low open)

All six fixed: "**Label:**" lines count as speakers only once such a label
repeats, from its first repeat on, so bold headings over notes stay notes;
only a repeated name ("Host:") is kept as a speaker, so a second "Date:"
line no longer hides the first; a "# Title - Transcript" file reads its
date and length lines before the transcript starts, and its heading is
recognised with an emoji or a trailing colon; "and Bob" in a list is Bob;
"WEBVTT - title" headers stay out of the transcript; a title's date is
found after its last separator that has one.

Codex's automated review of 6fc28f50 raised two P2s, both fixed: a zone
written with a time now sets the meeting's moment (it was dropped, so the
time was taken as the device's), and the 512 MB limit covers everything a
selection unpacks, not each ZIP on its own.
Its review of 107d57b8 raised two more P2s, both fixed: a picked file over
512 MB is refused before its bytes are read (a ZIP's own size was no longer
checked), and a WebVTT cue whose words are a number keeps them; only a
number on the line above a cue's time is its identifier.
Its review of e2ae2426 raised two more P2s, both fixed: participants of a
transcript-only file are saved with the meeting (in its notes record, which
doesn't count as notes for re-imports), and "Send the deck (Friday)", as
VoiceiQ's Export writes a deadline without an owner, comes back with its
deadline.
Its review of 02ec5255 raised three more P2s, all fixed: VoiceiQ's Export of
part of a transcript ("## Transcript (0:00 to 1:00)") is read as a
transcript; a blank line between "Participants:" and its list no longer
ends the list; any WebVTT cue identifier ("cue-1") is skipped by its place
above the cue's time.
Its review of 1b6500f6 raised one more P2, fixed: a transcript file with
attendees, imported after the meeting's notes file, adds its participants to
notes, so separate imports end where a joint one does. Its next review
pointed out that a newer notes file then dropped them: the notes digest now
leaves participants out (unchanged for every earlier import, which had
none), a replacement that lists no one keeps the attendees already here,
and a notes file's own attendees update them, while a transcript file only fills
an empty list.

## Neon review, round 3 (84/100: 2 Medium, 3 Low new; round 2 all closed)

All five fixed: an attendee list ends at its blank line and takes only
names, so bullets after it stay notes; written zones use fixed offsets (BST
had read as Dhaka, CEST and AEST as the device's zone, EST as New York with
daylight saving); a transcript file's attendees reach a meeting with no notes
yet, and a notes file's list no longer replaces one under notes changed here;
"(may need review)" and "(100/sec)" are no deadlines; only a line that opens
a WebVTT block before its time is a cue identifier.

## Neon review, round 4 (95/100, passes; one Low)

Round 3's five items closed. The one Low, fixed before merging: attendees
written for a meeting with no notes yet keep their baseline under the
title already there, so a later notes file whose title is cased
differently still updates the notes (test added for that path).

## 0.12.0 release check (two Lows, fixed after the merge)

The release check passed the import on a signed build and found two Lows,
fixed in a follow-up PR:

- A meeting dated by day only showed "12:00 AM · Granola" in the meetings
  list on both apps, while its header showed no time. `MeetingMeta.timeText`
  is now nil for such an import, and the Mac and iPhone lists, the Markdown
  export and the import preview's skipped rows all use it.
- A footer link written as a Markdown link ("Chat with meeting transcript:
  [link](https://…)", or a lone `[Open in Granola](…)`) right after the
  action items, with no `---` above it, became another action item in raw
  Markdown. Link lines in `<…>` or `[text](…)` form are now read as the
  meeting's link and left out of the notes, as bare addresses already were.

Neon reviewed the follow-up PR #317 at 7401c5dd and scored it 95/100, with no High or Medium. The run took 334 s; Gemini's 5-hour quota went from 98% to 95% and the weekly quota from 73% to 72%. Its one Low was fixed before merging. A labelled value now counts as a link only when the whole value is one address, so "URL: http2 migration…" and "Link: https://… needs VPN" stay in the notes. Two links side by side are no longer saved as a single garbled address. The iPhone simulator check at 7401c5dd passed: the list row shows no time, the action items are exactly three, and a re-import adds nothing.
