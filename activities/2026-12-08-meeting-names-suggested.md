# 2026-12-08: Suggested names, probation, and what Transcripted and Scribe v3 offer

## Why

cyron (8 Dec), after #338: ElevenLabs Scribe v3 "can learn names of the
participants"; can VoiceiQ learn each speaker's voice and use it across all
meetings? He shared the Transcripted author's write-up (r3dbars/transcripted,
open-source, local speaker recognition) and asked to adopt what is better,
keeping naming local, universal and model agnostic.

## Transcripted's recipe against #338

| Transcripted | VoiceiQ with #338 | Change here |
| --- | --- | --- |
| Mic and system audio as separate tracks | Same since meetings began | None |
| Local voiceprints; trust a match only with a good score and a clear gap to the runner-up | 0.3 cosine distance and a 0.1 gap (86 right, 0 wrong, 4 unnamed on AMI) | None; codec test below |
| Raise the bar for short clips | 5 s minimum | None: on AMI, a voice from one ~9 s chunk named 230 right, 0 wrong at 0.3/0.1; the gap rule already rejects the noisy ones |
| Several snapshots per person | Up to 8 prints per person, matched by the nearest | None |
| Window and calendar for day one, as one-click suggestions | Screen names and calendar elimination, shown as names with no sign they are guesses | Suggested names show their reason and a Confirm (Mac) or choose-to-confirm (iPhone) |
| Update a print only on a rock-solid match, 15 % or 5 % toward it; freeze when uncertain | Prints came only from names the user typed | Adopted (cyron, 8 Dec: "I want what that author wrote"): an average per person moves 15 % (within 0.2, 0.3 clear) or 5 % (within 0.3, 0.2 clear); anything unsure moves nothing. A call-window or calendar name starts a new person on day one |
| After a correction, the profile goes on probation | Not handled | A voice name typed over puts that person's voice on probation until the user names them in a later meeting |
| Silent names only after five confirmed meetings | Voice names shown at once | Shown, but marked as suggested until confirmed, so no speaker goes unnamed |
| Accessibility never a hard dependency | Voices and manual naming work without it | None |

## ElevenLabs Scribe v3 speaker names

`infer_speaker_names` (realtime `scribe_v3_live` with `diarize=true`) names
speakers from what is said: introductions, greetings, people addressed by
name. It does not learn voices and remembers nothing between sessions. It is
cloud only and needs a new provider and key. VoiceiQ's notes model already
names speakers from the conversation on any transcript, and AssemblyAI's
equivalent (speaker identification) was rejected for wrong names. Not
adopted. Learning a speaker's voice across meetings is what #338 does on
device.

## Measured (8 Dec)

DiarizeProbe on the Mac mini over AMI ES2004a-d, IS1009a and TS3003a, far
and room tracks, clean, through Opus 16 kbps VoIP (libopus) and through
8 kHz G.711 mu-law, all decoded back to 16 kHz. `eval/meetings/learning.py`
replays 21 meetings per sequence: each group named only by clue in its
first meeting, by voice after, never typed; six sequences rotate the audio.

| | right | wrong | unnamed | updates | to the wrong person | closest two people |
| --- | --- | --- | --- | --- | --- | --- |
| Learning, all audio | 344 | 0 | 112 | 344 | 0 | 0.342 |
| No learning, all audio | 322 | 0 | 134 | 0 | 0 | 0.342 |
| Learning, clean only | 132 | 0 | 18 | 132 | 0 | 0.520 |
| Learning, Opus only | 130 | 0 | 32 | 130 | 0 | 0.499 |
| Learning, phone only | 113 | 0 | 31 | 113 | 0 | 0.342 |

- No wrong name and no update to the wrong person in any audio. Two people
  never came within 0.3 (a merge); the closest was 0.342, on phone audio.
- Learning names 22 more speakers than frozen voices. On clean audio the
  learned voices end within 0.028 of each person's true voice (0.178
  without learning). A voice first heard on a phone line starts up to 0.42
  from the clean one with or without learning; learning doesn't make it
  worse.
- Opus only ever adds a small cluster (about 20 s, mixed). G.711 drops one
  in IS1009a far (two quiet speakers, 55 s and 49 s, become one) and in
  TS3003a (a 33 s mixed cluster is lost). That merge happens inside the
  speaker model on phone audio, before naming; a day-one clue then names
  the merged voice for the speaker who talked more.

## Not checked

Learning over real calls (the replay uses AMI headset meetings with
simulated codecs). The Mac Assign speakers Confirm button on a signed build (AGENTS.md allows
no Debug build checks of the Mac app).
