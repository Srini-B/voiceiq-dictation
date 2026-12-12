# 2026-12-12: Replace the original Core ML Nano exports

[FluidAudio #1243](https://github.com/FluidInference/FluidAudio/pull/1243)
replaced the fp16 `pow` that corrupts RMSNorm on some Neural Engines.
VoiceiQ and both eval packages pin `21da845b`. The Mac keeps its GGUFs.

I ran `gen_cohere_manifest.py` on `FluidInference/cohere-transcribe-2.0-nano-coreml`
at `98f452ae43451bd13c66d9a9ef697f439c5e8a61` with `q8` restricted to the
compiled v3 encoder, v4 decoder and vocabulary. The Hub still carries the
broken exports alongside the new ones. I checked all 11 sizes and hashes
against LFS metadata or downloaded Git files. The old encoder and decoder
graphs contained 145 and 29 `pow` operations respectively. Neither new graph
contains one.

A revision change alone would let stale-file cleanup erase the old marker
without requesting another download. A separate folder lets launch cleanup
record the verified install first and reuse the existing replacement flow.
See [PR #357](https://github.com/Srini-B/voiceiq-dictation/pull/357) for the
Apple checks. The Simulator cannot verify Neural Engine behavior.
