# Meetings evaluator

Runs recorded-style meetings through VoiceiQ's own meeting code and writes
what the app would show, one JSON per meeting, for a scorer to compare with
the reference. It uses the same steps `MeetingEngine` runs after a recording
stops:

1. `MeetingTranscriber` transcribes with AssemblyAI STT-3.7 and lets the on-device
   speaker model (pyannote community-1) decide who on the far side said what.
2. `ScreenSpeakerNames.match` names speakers from the call window's names.
   `ScreenSpeakerNames.byAddress` then names a voice that answers right
   after someone addresses an invitee or on-screen name ("Nihal, can you…"),
   before the notes are written.
3. `MeetingNotesPrompt` writes the notes, and `ScreenSpeakerNames.byElimination`
   names the last unnamed voice from the calendar.
4. Speakers are named as the meeting screen names them
   (`MeetingMeta.displayName`). The note owner, shown as "You" in the app,
   is written with their name.

Nothing here holds a key or a recording. `prepare.py` downloads AMI at run
time and renders the synthetic meetings with macOS voices.

## Run

On a Mac with Xcode, ffmpeg and python3:

```sh
cd eval/meetings
python3 prepare.py ~/evaldata                  # AMI ES2004a + synthetic meetings
ASSEMBLYAI_API_KEY=… swift run -c release MeetingsEval ~/evaldata ~/evalout
```

`MeetingsEval DATA OUT [meeting-id …]` runs only the meetings named.
`EVAL_NO_SPEAKER_MODEL=1` runs without the on-device speaker model.
`EVAL_LEARN_NAMES=1` names each meeting's far-side speakers by hand after it
runs, from its reference.json, as a user would in Assign speakers, so the
meetings after it (in name order) can be named by voice (`SpeakerVoices`).
`EVAL_FORCE_RETRY=1` sends the first notes request with the no-action retry
already appended, to test the retry text on meetings whose drafts never trigger it.
An account without an LLM Gateway balance gets transcripts but no notes,
so M2–M4 score and M1 counts only names from the call window.
MeetingsEval keeps its own files in `~/Library/Application Support/VoiceiQ-MeetingsEval`,
never in the app's data folder: the speaker model (21.6 MB, downloaded on the first run)
and `transport.jsonl`, the log of every request attempt.

## Meetings

| Folder | What it tests |
|---|---|
| `ami-ES2004a` | AMI ES2004a (CC BY 4.0), 17.5 min, four people. The speaker who talks most is the mic; the other three headsets summed are the far side. People are named by their AMI role ("Project Manager"), as the abstractive summary names them, and the owner's role is passed as the owner's name. No calendar. |
| `s1-one-to-one` | Two people on Zoom, gallery view, one invitee. |
| `s2-three-people` | Three people on Meet in Chrome: one single-word name (Nihal), two male voices, as on 2026-11-23. |
| `s3-four-people` | Four people on Teams, names said in passing. |
| `s4-names-unsaid` | Three people on a Slack huddle with no window names; one person never says their name and is named only by the calendar. |
| `*-echo` | The same meeting with the far side leaking into the mic through the speakers (60 ms late, a third of its level). |

Run `prepare.py` from Terminal.app, not from a background process such as an
Amp runner. Siri neural voices like Aman read files that macOS lets only
Terminal reach, and `say` fails without them. Check every new render: on
2026-11-28 `s3-four-people` was rebuilt because its earlier Aman render had
garbled Rahul's lines (see `activities/2026-11-28-eval-s3-aman-regen.md`).

Each folder holds `mic.caf` and `system.caf` (16 kHz mono, as the app records),
`input.json` (what the app knows: owner, call app, calendar invitees, whether
the call window shows everyone) and `reference.json`.

## Output

`OUT/<id>.json`:

```json
{
  "id": "s2-three-people",
  "segments": [{"start": 0.5, "end": 4.1, "speaker_name": "Cyron Das", "speaker_id": "you", "text": "…"}],
  "participants": ["Cyron Das", "Nihal", "Muhammed Hafeed"],
  "notes": "# Title\n…markdown, as Export writes it…",
  "seconds": {"transcribe": 21.4, "notes": 5.2}
}
```

`reference.json` has `participants` (names, or null for AMI), `segments`
(`start`, `end`, `speaker`, `text`), `summary` (AMI's abstractive summary, or
the script's decisions and action items), and for synthetic meetings
`decisions` and `actions` with owners.

## Cost

Every AssemblyAI call a meeting makes is metered the way the app meters it
(`UsageMeter`), priced by `PriceBook` **at January 2027 prices** (2027-01-02), and written to the output (values illustrative):

```json
"usage": [{"stage": "meetingSummary", "model": "gemini-3.8-flash", "text_in": 2001,
           "audio_in": 0, "image_in": 0, "cached_in": 1500, "text_out": 410,
           "audio_out": 0, "thought_out": 0, "estimated": false, "cost_usd": 0.0064}],
"duration_seconds": 1049.2, "transcribe_cost_usd": 0.41, "notes_cost_usd": 0.012,
"cost_usd": 0.42, "cost_usd_per_hour": 1.44
```

`transcribe_cost_usd`, `cost_usd` and `cost_usd_per_hour` are left out under
`EVAL_TRANSCRIPTS` (no transcription ran), and any total is left out when a
call had no price. A notes prompt is a fixed cost, so a 70-second call's per-hour
figure is meaningless; take the meeting-hour cost (scorecard C1) from long
meetings such as AMI.

## Speaker voices

`DiarizeProbe MODEL_DIR OUT_DIR AUDIO…` runs the app's speaker model
(`LocalMeetingJob`) on 16 kHz mono files, levelled as the app levels the far
track, and writes each file's clusters with every chunk embedding; it
prints how many speakers the clustering found and how many the app keeps
after split-off pieces join their speaker. `voices.py DIR` reads those
files for AMI meetings (`DIR/diarize/ami-<meeting>-<far|room>.json`) with
prepare.py's references and an `ami-speakers.json` built from the corpus's
`meetings.xml` (each meeting's speaker letter → role and global id), and
prints how far one person's voices are across meetings, how close two
people's come, and right, wrong and unnamed counts for the naming
thresholds in `SpeakerVoices`.

```sh
swift build -c release -Xswiftc -enable-testing --product DiarizeProbe
"$(swift build -c release -Xswiftc -enable-testing --show-bin-path)/DiarizeProbe" MODEL_DIR ~/probe/diarize *.wav
python3 voices.py ~/probe
```
