# FluidAudio 0.18.8, 2026-12-21

The app and both evaluation packages pin `7e73ea3` (0.18.8). The Mac keeps its GGUF speech models. For iPhone and iPad, the installer and inference code share one decoder choice. The iPhone 12 family, iPad Air 4 and iPad 10 keep their existing v4 download because [FluidAudio found a slowdown on A14](https://github.com/FluidInference/FluidAudio/commit/e05cb63).

I checked the 16 files at `FluidInference/cohere-transcribe-2.0-nano-coreml` revision `e7abe352` against the Hub tree. Nine files matched LFS sizes and SHA-256 digests. For seven Git files I checked the downloaded bytes against the Git blob IDs and computed SHA-256. The INT8 decoder needs the separate cross-attention model. The full download is 454,448,193 bytes, down from 529,766,194. A separate folder keeps the old verification marker available to launch cleanup so it can request a replacement.

The Nano tests failed nine assertions on `bd012f8d` and passed 4/4 on `eaa0b476`. They caught the non-A14 decoder choice, the missing cross-attention files, the old size and the reused folder.

CodeRabbit identified two upgrade cases. A failed cleanup can leave the old verification marker behind. VoiceiQ remembers which folders still need removal so the marker cannot restart a cancelled download. Keeping both models would cost another 530 MB, so a rollback to a v4-only build requires a manual Nano download in Settings.

## Voice matches stayed the same on two AMI meetings

FluidAudio changed the offline diarizer's `warmStartFa` default from 0.07 to 0.1. The Mac mini ran the release `DiarizeProbe` and `eval/meetings/voices.py` once per version on the same public AMI ES2004a and ES2004b far microphone tracks. Both used the app's automatic speaker count, speech leveling and model `df2625ac79a7ac6b65ad868fee6d80f320da4232`. Both builds, probes and scoring runs exited 0.

| FluidAudio | Speakers A / B | Segments A / B | Chunks A / B | Clusters ≥70% pure | Correct / wrong / missed at T=0.30, M=0.10 |
|---|---|---|---|---|---|
| 0.18.7 (`5c8a5e1e`) | 4 / 4 | 84 / 170 | 397 / 1,171 | 7 of 8 | 5 / 0 / 2 |
| 0.18.8 (`eaa0b476`) | 4 / 4 | 84 / 171 | 397 / 1,171 | 7 of 8 | 5 / 0 / 2 |

All six threshold and margin settings gave the same counts across versions. Meeting B gained one segment. Two meetings cannot establish accuracy on other calls.

Release check for cyron: upgrade a real iPhone with Nano already installed, check the replacement download and dictate on device. An A14 phone should keep its existing download.
