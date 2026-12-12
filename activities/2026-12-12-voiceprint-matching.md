# 2026-12-12: Compare distant voices with Accelerate

Most examples in a library belong to other people. VoiceiQ now uses vDSP
to rule those out and takes the minimum without allocating a combined
array and a score array per person. Nearby voices keep the original Float
sum because even a rounding difference can change which speaker gets a name.

Compare release builds with `VOICE_BENCH=1 swift test -c release --package-path VoiceIQCore --filter testVoiceLibraryScan` using the same test on both revisions.

## The same recordings gave the same decisions

The Mac mini ran DiarizeProbe on `6f877abc` and `ca1bed7f`. The parsed
JSON matched on each recording, including the voiceprints.

| Recording | Speakers before / after | Segments before / after | Chunks before / after |
| --- | --- | --- | --- |
| AMI ES2004a room | 4 / 4 | 113 / 113 | 548 / 548 |
| AMI ES2004b room | 5 / 5 | 187 / 187 | 1291 / 1291 |
| S3 far | 3 / 3 | 10 / 10 | 44 / 44 |

At distance 0.3 and margin 0.1, `voices.py` gave 8 right, 0 wrong and
0 missed on AMI before and after. The Swift replay agreed on all 24
naming and learning decisions and 24 owner checks. The probe, voice
check, Swift tests (language cases excluded) and unsigned Mac and iOS
builds exited 0 on both revisions.

## The in-memory library scan ran 6.50 times as fast

Each scan named four speakers against 100 people with an average and
eight 256-value examples each. Five alternating release runs per revision
timed 500 scans each. All 5,000 scans returned all four expected names.

| Revision | Median per 500 scans | Range |
| --- | ---: | ---: |
| `6f877abc` | 370.732 ms | 370.271–375.534 ms |
| `ca1bed7f` | 57.012 ms | 56.779–57.106 ms |

This measures `SpeakerVoices.named`, including sorting and assigning names.
It excludes loading files, building the library and running FluidAudio.
Removing the scalar check for nearby voices failed nine exact-distance
assertions (exit 1). The guarded version passed (exit 0). Those failures
show rounding differences, not nine incorrect names.
