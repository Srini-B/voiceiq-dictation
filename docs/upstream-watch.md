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
| [Hex](https://github.com/anomalyco/hex) | MIT | Mac dictation, meetings on two tracks, speaker names from the call window, iPhone keyboard, offline cleanup | `7b1d4281` (2026-12-07); keyboard synced to `0866310d` (2026-12-08) |
| [FluidVoice](https://github.com/altic-dev/FluidVoice) | GPL-3.0, clean room | Mac dictation and meeting notes on device | `ae8a2542` (2026-12-07) |
| [Blurt](https://github.com/AssemblyAI/blurt) | MIT | AssemblyAI's own Mac dictation app: how it uses STT-3.7, streaming, keyterms and prompts, the LLM Gateway, latency and errors. Items touching the transcription request, the realtime session or the writer prompt go to the AssemblyAI owner thread | `ff3e9d4` (2026-12-07) |
| [Superwhisper changelog](https://superwhisper.com/changelog) | Closed, clean room | Mac and iPhone dictation, meetings, keyboard | macOS 3.5.2, iOS 3.7.1 (2026-12-07) |
| [Wispr Flow what's new](https://wisprflow.ai/whats-new) | Closed, clean room | Dictation accuracy, Notetaker | 2026-12-03 entry, v2.0.6 (2026-12-07) |
| [Aqua Voice changelog](https://aquavoice.com/changelog) | Closed, clean room | Dictation, Notetaker, MCP | Mac 0.21.51, iOS 1.1.17 (2026-12-07) |

X/Twitter is not watched (cyron, 2026-11-26).
