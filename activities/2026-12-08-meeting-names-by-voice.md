# 2026-12-08: Meeting names by voice, and Cohere's on-device features

## Why

cyron (8 Dec): meetings are fine, but participant names are sometimes
missing or wrong. He pointed at OpenOats (yazinsai/OpenOats), which also
uses Cohere Transcribe 2, asked for every Cohere feature on device only,
and later that the improvements be universal (every call app and in
person, Mac and iPhone) and model agnostic (whatever model transcribed
the meeting).

## OpenOats

Read at `b98897d3` (7 Dec). Nothing to borrow for names: v2 has no
diarization and labels speakers "You" (mic) and "Them" (system audio); its
Cohere Transcribe 2 is a cloud preset, with no on-device Cohere. Its older
1.x branch named a speaker from the calendar only when exactly one remote
voice and one other invitee were left, the same rule as VoiceiQ's
`byElimination`.

## What changed

- **Names from voices** (docs/MEETINGS.md, Names from voices). After any
  transcription, each speaker's voice comes from the on-device speaker
  model and is saved with the meeting (and synced). A speaker the user
  named becomes a known voice; a later meeting names the closest unnamed
  voice within 0.3 and 0.1 clear of any other known name, after the screen.
  A room recording finds the owner by their voice from calls. The speaker
  model now also runs on the iPhone, for its room recordings.
- **Split-off pieces join their speaker.** A cluster of under 10 chunks
  within 0.4 of one other speaker's voice, 0.2 clear of the rest, joins it.
- **Cohere on device.** Detect joins the language picker. A window that
  ran out of decoder slots is decoded again in pause-aligned chunks.
  FluidAudio moves to 0.18.6. Clean mode is not used, word timestamps are
  not in the Core ML export, and Cohere has no diarization or vocabulary.

## Measured (Mac mini M2, 8 Dec)

- DiarizeProbe on 17 recordings: the Meet mock's Lena Fischer split into a
  7-chunk first-turn cluster 0.304 from her own voice (next 0.922); no other
  cluster had under 10 chunks.
- Voices across meetings (AMI ES2004a-d, IS1009a, TS3003a; far sides and
  rooms): same person 0.03-0.42 apart, different people at least 0.58;
  naming at 0.3/0.1 gave 86 right, 0 wrong, 4 unnamed (`eval/meetings/voices.py`).
- Cohere, 80 hard-audio clips, WER against what was said: Nano 7.5% with
  English or Detect, 8.8% clean; full 7.1% with English or Detect, 8.4%
  clean. Clean dropped real words on accented and far-field speech.
- With the merge on 26b68330 the Meet mock gives 3 speakers (4 clustered),
  and Lena's three turns (32.9-40.2, 62.2-73.0, 84.6-91.9 s) all land on
  one speaker. s1-s4 and AMI ES2004a (far and room) keep their counts; the
  4th ES2004a far voice is the owner's room leak and stays apart.
- VoiceIQCore on 26b68330: 618 tests, 0 failures, 1 skipped (needs a US
  keyboard layout). VoiceIQ (macOS) and VoiceIQiOS (simulator and device)
  build unsigned.

## Not measured

MeetingsEval end to end with names learned meeting to meeting: the Mac
mini runner has no AssemblyAI test key in its environment. A laptop room
mic against a headset voice (AMI's rooms here are summed headsets); a real
call; the iPhone's speaker model and the Detect item seen on a device.
