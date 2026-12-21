# AMI speaker comparison, 2026-12-21

Keep `warmStartFa` at 0.07. The 0.26.0 review required that 0.1 do no worse on speaker counts, voice matches or diarization error rate (DER). The first two tied. At 0.1, ES2004b far gained one segment (170 to 171) and three 10 ms error frames. Five runs per setting reproduced the same segments on that track. The difference is small and says little about other calls.

| Tracks | DER at 0.07 | DER at 0.1 | Voice matches at both settings (correct / wrong / missed) |
|---|---:|---:|---:|
| Six far sides | 58.3477% | 58.3484% | 34 / 0 / 8 |
| Six rooms | 10.5881% | 10.5881% | 42 / 0 / 0 |
| All 12 | 28.5847% | 28.5850% | 86 / 0 / 4 |

The pooled totals were 323,718 and 323,721 errors over 1,132,486 reference speaker frames. The combined voice run enrolls both tracks per meeting, so its counts are not the sum of the two separate runs.

## Speaker counts matched across settings on every track

The raw and app counts agreed. Far sides have three reference speakers, rooms four. Five tracks matched the reference count at both settings. Each error column gives error frames over reference frames. Only the arrow marks a change from 0.07 to 0.1.

| AMI meeting | Far speakers | Far errors | Room speakers | Room errors |
|---|---:|---:|---:|---:|
| ES2004a | 4 | 12,122 / 39,908 | 4 | 8,896 / 66,482 |
| ES2004b | 4 | 36,860 → 36,863 / 136,534 | 5 | 14,808 / 179,155 |
| ES2004c | 4 | 70,921 / 117,376 | 4 | 12,540 / 177,682 |
| ES2004d | 4 | 22,007 / 100,666 | 4 | 19,572 / 145,396 |
| IS1009a | 4 | 36,686 / 21,204 | 4 | 7,120 / 51,454 |
| TS3003a | 3 | 70,397 / 11,052 | 3 | 11,789 / 85,577 |

Far-side DER can exceed 100% because the other headsets pick up the owner, whom the far-side reference excludes. Before the collar, owner speech overlapped 66,342 of 68,913 frames detected outside remote speech on TS3003a and 31,498 of 33,114 on IS1009a.

## Reproduction

The Mac mini built `eval/meetings` twice from `bc35c86c` with FluidAudio 0.18.8 (`7e73ea3`) and speaker model `df2625ac`. Only `config.clustering.warmStartFa` differed. Use `swift build --package-path eval/meetings -c release -Xswiftc -enable-testing --product DiarizeProbe` for each build.

For each [AMI meeting](https://www.openslr.org/16/) (CC BY 4.0), use `prepare.py` with manual annotations 1.6.2. Use `system.caf` for far and `mix` of all four headsets for room. Run both probes on each identical input before moving to the next. Score `segments` with `score.mapping` and `score.der` using the 250 ms collar, excluding the owner only from far references. Run `voices.py` on each subset and both together at distance 0.30 and margin 0.10.

## Retirement test isolation

With four stale entries seeded, the original test saw all four before its first fixture operation and left an empty array after return. The reported `replacementDue` failure did not reproduce. Clearing `retiredSpeechFoldersAwaitingRemoval` at entry and in `defer` made both absence checks pass on `2b07c686`. The unmodified test also passed.
