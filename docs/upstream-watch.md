# Upstream watch

The sources the Hex and FluidVoice watch follows every two days, and what was
last reviewed in each. Each run reviews only what is new since that point and
records its decisions in `activities/`.

Licences decide what may be reused. MIT, Apache or BSD code may be adapted,
credited in `THIRD_PARTY_NOTICES.md`. For GPL, AGPL, unknown or closed
sources, only the behaviour may be described and rebuilt in our own words
(clean room, see `CONTRIBUTING.md`). Nothing is used for model training.

| Source | Licence | Why follow it | Last reviewed |
|---|---|---|---|
| [Hex](https://github.com/anomalyco/hex) | MIT | Mac dictation, meetings on two tracks, speaker names from the call window, iPhone keyboard, offline cleanup | `5a9d956c` (2026-12-03) |
| [FluidVoice](https://github.com/altic-dev/FluidVoice) | GPL-3.0, clean room | Mac dictation and meeting notes on device | `69dd1b14` (2026-12-03) |
| [Blurt](https://github.com/AssemblyAI/blurt) | MIT | AssemblyAI's own Mac dictation app: how it uses STT-3.7, streaming, keyterms and prompts, the LLM Gateway, latency and errors. Items touching the transcription request, the realtime session or the writer prompt go to the AssemblyAI owner thread | `91f58ea4` (2026-12-03) |
| [Superwhisper changelog](https://superwhisper.com/changelog) | Closed, clean room | Mac and iPhone dictation, meetings, keyboard | macOS 3.4.0, iOS 3.5.1 (2026-11-28) |
| [Wispr Flow what's new](https://wisprflow.ai/whats-new) | Closed, clean room | Dictation accuracy, Notetaker | 2026-11-24 entry (2026-11-28) |
| [Aqua Voice changelog](https://aquavoice.com/changelog) | Closed, clean room | Dictation, Notetaker, MCP | 0.21.51, 2026-11-14 (2026-11-28) |

X/Twitter is not watched (cyron, 2026-11-26).
