# 2026-12-12: Review voices across meetings

The Mac lists each meeting and speaker separately. Two recordings can
carry the same wrong name, and changing both at once could teach VoiceiQ
the wrong voice again. Each correction goes through the meeting's normal
rename and sync path. A changed print or meeting invalidates an open edit.

The list uses the same learning pass as automatic naming. It excludes the
owner and incompatible models, accepts original untagged WeSpeaker prints,
and keeps short examples available for labeling. It adds no identity store
or model. Sample playback uses the same track selection as Assign speakers.

## The review list did not change automatic naming

The Mac mini compared `6f877abc` with `16aeae8e` on the same audio.
DiarizeProbe returned identical parsed JSON, including voiceprints.

| Recording | Speakers before / after | Segments before / after | Chunks before / after |
| --- | --- | --- | --- |
| AMI ES2004a room | 4 / 4 | 113 / 113 | 548 / 548 |
| AMI ES2004b room | 5 / 5 | 187 / 187 | 1291 / 1291 |
| S3 far | 3 / 3 | 10 / 10 | 44 / 44 |

At distance 0.3 and margin 0.1, `voices.py` returned 8 right, 0 wrong and
0 missed on AMI both times. The Swift replay matched all 24 naming and
learning decisions and 24 owner checks. Both unsigned app builds passed.

The two review tests could not compile on the base because the review,
rename and sample APIs were absent (exit 1). Both passed on the branch.
The filtered Swift suite reported 666 tests, one keyboard layout skip
and no failures (exit 0).

## Signed Mac check

`scripts/release.sh` exited 0. Both notarizations and Gatekeeper passed.
The Mac mini ran installed build 101 with sync off and a separate data
folder. Both test menu lines appeared before seeding synthetic meetings.

The sheet showed the empty state, known and unnamed speakers, and
“Sample unavailable” for missing audio. Play changed to Stop and back.
Changing Alex to Chris in Team check-in persisted on disk and after
reopening the sheet. Planning session still showed Alex. Its metadata,
voiceprints and transcript were byte-identical to the originals.

The runner restored build 100, verified its executable hash and checked
that the saved defaults matched before relaunch. Neither test menu line
remained. The runner released the app lock and queue slot.
