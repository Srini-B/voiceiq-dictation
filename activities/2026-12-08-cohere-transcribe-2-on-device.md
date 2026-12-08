# Cohere Transcribe 2 replaces Fluid Speech on device

**When:** 2026-12-08. **PR:** #331. **Asked by:** cyron ("hex and fluidvoice and rest now provides cohere transcribe 2.0's both model based on device capability, lets provide it by replacing our local transcribe model").

## Decision

On-device dictation moves from Fluid Speech Mini and Pro (Parakeet TDT v3, CC BY 4.0) to Cohere Transcribe 2 Nano and Transcribe 2 (Apache 2.0, released 2026-12-07, Core ML by Fluid Inference). The Mac offers both and suggests the full model from 32 GB; iPhone, iPad and smaller Macs use Nano. AssemblyAI stays the main path. The English tools pack (Parakeet CTC dictionary correction) went with Parakeet: Cohere takes no vocabulary.

Licence check: both model cards are Apache 2.0 with no added terms; the Core ML conversions carry the same licence. FluidVoice (GPL-3.0) was not read for code; FluidAudio (Apache 2.0) supplies the pipeline.

## Why these lines

Mac mini M2 16 GB, 80 hard-audio clips (docs/ON_DEVICE.md, Measured): English WER Nano 7.6%, full 7.5%, Pro 8.1%, Mini 8.9%. The full model's FP16 encoder on the CPU swapped the Mac for 17 minutes without finishing a clip, so it runs on the Neural Engine (4.2 GB resident) and is suggested only from 32 GB. Offline speed is not a goal (cyron, 2026-12-08).

## Known limits

- 14 languages (ar, de, el, en, es, fr, it, ja, ko, nl, pl, pt, vi, zh). 16 of Fluid Speech Pro's 25 are gone from on device (Swedish, Czech, Russian, Ukrainian and others); they stay on AssemblyAI.
- Tamil is not an on-device language, as before. Tamil spoken into an on-device English dictation comes out as transliteration (Nano) or unrelated English (full).

## Migration

Launch deletes `Models/parakeet-v3`, `Models/fluid-speech-pro`, `Models/english-tools` and Core ML's prepared copies (up to about 1.8 GB) and, for installs that dictate on device, starts the suggested Cohere download (530 MB Nano, 4.26 GB full).

## iPhone memory check

Nano loads in the iPhone app's own process, and iOS ends the app when a load passes its memory limit. Following Hex (anomalyco/hex, MIT; the idea and its 1,000 MiB line, code written here), a dictation, Retry or warm-up loads Nano only when `os_proc_available_memory` reports at least 1,000 MiB free. A phone short of memory sends the dictation to AssemblyAI, or without a key fails with "Not enough free memory. Close some apps and Retry from History." History's Retry says the same through `TranscriptionError.notEnoughMemory`. Neon's first review (76) found the reason was kept in one shared flag that a background retry could overwrite; it is now carried per dictation and per Retry, and a device reporting 0 free bytes no longer counts as unlimited. The 0.13.0 release review (Neon, 83) found that a live dictation skipped for memory with no key still saved error code `auth`: the coordinator now carries the skip on its session and reports the refusal as `memory` (`DictationFailure.notEnoughMemory`), the same as a Retry. `testTooLittleMemorySkipsTheModel` covers it. The Mac model choice is left alone here: the Mac moves to GGUF models in the same release (cyron, 2026-12-08).

## Empty decodes no longer upload audio

The 0.13.0 release re-review (Neon, 74) found a High privacy bug: an on-device decode that heard no words returned nil, and nil meant "fall back to AssemblyAI", so the recording was uploaded. The Mac release check saw a pink-noise dictation send 101,500 bytes to STT-3.7, against the Settings text "never as audio". The nil-as-fallback contract dates from e0b98844 (22 Nov); #342's transcribe.cpp VAD made noise decode to "" every time. Now an empty decode is an empty output, `LocalTranscriber.finish` throws `emptyTranscript`, and only a model that could not run falls back. Live dictation, History Retry and launch recovery all follow it.

## Verification

GitHub CI (core tests, App build, iOS build) green; Mac mini `swift test` 612 tests, 0 failures; unsigned VoiceIQ and VoiceIQiOS builds; eval harness on Mac and iOS Simulator. Not checked yet: the signed app's migration and download in test mode, left to the release's Mac check.
