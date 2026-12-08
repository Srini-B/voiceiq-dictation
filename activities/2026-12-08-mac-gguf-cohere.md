# Mac: Cohere Transcribe 2 from Handy's GGUFs through transcribe.cpp

**When:** 2026-12-08. **Asked by:** cyron ("i dont want the 4gb one, i want the 2.35 from hex on Mac including nano"; "i can go be handy repo as its popular, other items on higgingface may need credebility check"). Ships in the same release as #331's Cohere move, so the Mac goes from 0.12's rule (Core ML Nano under 32 GB, FP16 full from 32 GB) straight to the GGUFs.

## Decision

The Mac runs Cohere Transcribe 2 (2.35 GB) and 2 Nano (528 MB) from Handy's Q8_0 GGUFs through transcribe.cpp v0.6.0 on Metal, in the VoiceiQLocalSpeech helper. Macs with 16 GB or more default to the full model, smaller Macs to Nano; either can be picked. iPhone and iPad keep Core ML Nano. The 4.26 GB FP16 Core ML manifest is gone.

## Why these files and this engine

- No smaller Core ML build loads in FluidAudio. FluidInference's repo after our pin (3e9a4f2e) only added a model card and config; FluidAudio main still knows only `f16/`. Community Core ML builds (8-bit 2.28 GB from FluidVoice-Labs, neeeeser and kaptionai; 4-bit 1.21 GB from KitKatL) each need their own pipeline (different encoder inputs and outputs), have no downloads, and FluidVoice's pipeline is GPL-3.0.
- Handy (cjpais/Handy, MIT, 41.8k stars) runs every model through transcribe.cpp; its catalog (`@handy-computer/models` 0.5.0) downloads `handy-computer/cohere-transcribe-2.0-gguf@c5ee570b` and `-nano-gguf@e964315c`, Q8_0. They are byte-for-byte Hex's pins (#3538). Credibility check: Handy's own Hugging Face org, 73.8k and 19.4k downloads, base_model set to the CohereLabs originals, Apache-2.0, only .gguf files and a README (no pickle, no custom code). SHA-256 and sizes are pinned in `CohereTranscribeManifest.swift`.
- transcribe.cpp (MIT, bundling ggml, miniz and Silero VAD, all MIT) ships a prebuilt xcframework; SwiftPM fetches it by checksum and only the Mac helper links it, through its C API (no vendored Swift wrapper). Licences allow this use; texts are in THIRD_PARTY_NOTICES.md.

## Measured

Mac mini M2 16 GB, the same 80 hard-audio clips as #331 (the Core ML Nano control reproduced #331's row exactly). English pooled WER: GGUF full 7.6%, GGUF Nano 7.9% (two formatting differences), Core ML Nano 7.6%, FP16 full 7.5%. Full GGUF: 2.2 GB of memory-mapped weights plus 0.24 GB, no swap, first load 7.8 s (Metal shader compile), then 0.11 s; 33 s for the 80 clips. Nano GGUF: 12 s. Details in docs/ON_DEVICE.md, Measured.

## Migration

On the Mac, launch deletes `Models/cohere-transcribe-2` (FP16) and `Models/cohere-transcribe-2-nano` (Core ML) and Core ML's prepared copies, recording the owed download first (#334's pattern), then downloads the selected model's GGUF when Dictation is On device. A stored choice stays; an unset one follows the 16 GB line, so a 16 GB Mac that ran Core ML Nano downloads the 2.35 GB full model.

## Found on the way

Every GGUF process aborted at exit (`GGML_ASSERT([rsets->data count] == 0)` in ggml's Metal device teardown) when a model was still loaded. The helper now frees its model before exiting at EOF; its idle exit already ran after the session stopped.

## Verification

Mac mini: `swift test` 616 tests, 0 failures; unsigned VoiceIQ and VoiceIQiOS builds; helper links `_transcribe_run`, the iOS app and the Mac UI do not; installed app is arm64. Not checked here: the signed app's migration, download and dictation in test mode, left to the release's Mac check.
