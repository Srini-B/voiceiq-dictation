# 2026-12-12: Identify the model that made each voice

The meeting model can change who spoke when without changing how VoiceiQ
recognizes a returning speaker. We tagged new voiceprints with the WeSpeaker
export revision so a future change can identify which meetings need another
pass over the original audio. A vector of the same length from another
model can represent a different person.

The first export is the only one that wrote untagged voices. We kept its
missing tag on disk because rewriting it on read would make iCloud treat
untouched meetings as local edits. Older builds can read the added field
and ignore it. No audio or saved voices need migration for this change.

On the Mac mini, the new mixed-version test failed on the old code. It
learned an incompatible owner voice and lost Alex's name. With the change,
VoiceIQCore ran 652 tests with one skip and no failures. Both unsigned
app builds passed. Neither app was launched.

## Keep pyannote community-1 on Mac and iPhone

Nemotron assigned more words to the right person on AMI, but missed more
speech and merged two people in a three-person far track. In two runs on
`s3-four-people`, it gave every Sara and Grace turn to one speaker. The
current model separated them except for Grace's short turn at 44.99 s.
No later voice match can give two names to a single speaker.

The Mac mini ran DiarizeProbe on the same levelled audio at `51c8da6d`
with FluidAudio `c95fd7a2`. The baseline used the app's cluster merge.
Nemotron 3 used `c128-split-w8a8` at `25a90f97`, `processComplete` and
default segment thresholds. Both used WeSpeaker. For Nemotron, we joined
each speaker's nonoverlapping speech and embedded it in nine-second spans.

| Measure | pyannote | Nemotron |
|---|---:|---:|
| Diarization error, 17 clean recordings | 28.12% | 40.27% |
| Speaker confusion | 2.40% | 0.80% |
| Missed speaker-seconds | 652.11 | 2,383.23 |
| Wrong speaker on timed AMI words, clean | 5,889 | 3,978 |
| Wrong speaker on timed AMI words, Opus 16 kbps | 5,943 | 3,845 |
| Wrong speaker on timed AMI words, G.711 phone | 5,974 | 3,950 |

The 17 files were the four synthetic far tracks, the Meet mock and both
tracks of six AMI meetings. The time score counts overlapping speakers and
excludes 250 ms on either side of turn boundaries. On clean AMI, missed
single-speaker time inside words rose from 336.72 to 2,005.39 seconds.
Gaps between words account for only 2.02 and 26.24 missed seconds.

The word check replayed `FarSideSpeakers.label` and `settled` in Python
on AMI reference times, before transcript cleanup. It matched speaker IDs
one to one per file and excluded the owner on far tracks. Each condition
had 43,167 word instances across far and room mixes of the same six
meetings. A partial overlap or a nearby turn can still give a word the
right label. This measures attribution with known word times, not ASR.

## Naming improved on some AMI mixes

`eval/meetings/learning.py` replayed 21 meetings per sequence. Each row
counts correct names out of the same expected people per meeting, excluding
the owner's voice leaking into the far track. The mixed run rotates the
three conditions and both tracks. Neither model gave a wrong name or
updated the wrong person's voice in any run.

| AMI audio | pyannote error | Nemotron error | pyannote named | Nemotron named |
|---|---:|---:|---:|---:|
| Clean | 28.58% | 40.70% | 126/126 | 126/126 |
| Opus | 27.81% | 35.84% | 125/126 | 126/126 |
| Phone | 31.05% | 34.14% | 108/126 | 108/126 |
| Mixed replay | n/a | n/a | 331/378 | 338/378 |

The error columns measure diarization time on the 12 AMI tracks only.
Counting all detected clusters instead, the mixed replay gave pyannote
344 right and 112 unnamed, and Nemotron 354 right and 72 unnamed. The
closest two learned voices were 0.395 and 0.309 apart respectively.
VoiceiQ treats distances of 0.3 or less as possible matches.
