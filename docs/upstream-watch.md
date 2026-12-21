# Upstream watch

The sources the Hex and FluidVoice watch follows every day, and what was
last reviewed in each. Each run reviews only what is new since that point and
records its decisions in `activities/`.

Licences decide what may be reused. MIT, Apache or BSD code may be adapted,
credited in `THIRD_PARTY_NOTICES.md`. For GPL, AGPL, unknown or closed
sources, only the behaviour may be described and rebuilt in our own words
(clean room, see `CONTRIBUTING.md`). Nothing is used for model training.

| Source | Licence | Why follow it | Last reviewed |
|---|---|---|---|
| [Hex](https://github.com/anomalyco/hex) | MIT | Mac dictation, meetings on two tracks, speaker names from the call window, iPhone keyboard, offline cleanup | `f6c628d5` (2026-12-12); keyboard synced to `49feaee9` (2026-12-12) |
| [FluidVoice](https://github.com/altic-dev/FluidVoice) | GPL-3.0, clean room | Mac dictation and meeting notes on device | `c5470d03` (2026-12-12) |
| [Blurt](https://github.com/AssemblyAI/blurt) | MIT | AssemblyAI's own Mac dictation app: how it uses STT-3.7, streaming, keyterms and prompts, the LLM Gateway, latency and errors. Items touching the transcription request, the realtime session or the writer prompt go to the AssemblyAI owner thread | `9bb491f5` (2026-12-12) |
| [OpenOats](https://github.com/yazinsai/OpenOats) | MIT | Mac meeting notes on device, calendar naming | `ed7dd883` (2026-12-12) |
| [Transcripted](https://github.com/r3dbars/transcripted) | MIT | Mac meeting notes and dictation on device, voiceprints, local Cohere | `194a32b1` (2026-12-12) |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Apache-2.0 | VoiceiQ's single source for speaker separation and voiceprints, and the iPhone's Cohere runtime. Adopt a voice-identification change only after the voice test, before and after on the same audio | `v0.18.8` (`7e73ea3`), Nano v5 INT8 except A14, diarizer `warmStartFa` 0.1 |
| [audio.cpp](https://github.com/0xShug0/audio.cpp) | Apache-2.0 | Watch only: speech models in C++. transcribe.cpp stays on the Mac and FluidAudio on the iPhone | `5c3becb5` (2026-12-12) |
| [Superwhisper changelog](https://superwhisper.com/changelog) | Closed, clean room | Mac and iPhone dictation, meetings, keyboard | macOS 3.7.0 (2026-12-12); iOS 3.7.1 (2026-12-07) |
| [Wispr Flow what's new](https://wisprflow.ai/whats-new) | Closed, clean room | Dictation accuracy, Notetaker | 2026-12-10 entry, v2.0.9 (2026-12-12) |
| [Aqua Voice changelog](https://aquavoice.com/changelog) | Closed, clean room | Dictation, Notetaker, MCP | Mac 0.21.51, iOS 1.1.17 (2026-12-12, nothing new) |

X/Twitter is not watched (cyron, 2026-11-26).
