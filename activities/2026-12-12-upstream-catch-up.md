# 2026-12-12 upstream catch-up

The upstream watch resumed after the pause and reviewed everything each source
changed since its last baseline. The Space left the picks to the watch (cyron:
"you decide what needs to be and not", "Resume all activity."). Hex issues are
fixed in VoiceiQ as patches, never filed upstream (cyron, 12 Dec).

## What was reviewed

| Source | Range | Commits |
|---|---|---|
| Hex | `0d798b8a..49feaee9` | 194 |
| Transcripted | `0dfe640b..194a32b1` | 241 |
| Blurt | `ff3e9d4..9bb491f5` | 20 |
| FluidVoice | `ae8a2542..c5470d03` | 7 |
| FluidAudio | `c95fd7a2..21da845b` | 5 |
| OpenOats | `b98897d3..ed7dd883` | 2 |
| audio.cpp | `1b2158dc` | 0 |

The closed-source changelogs (Superwhisper, Wispr Flow, Aqua Voice) were read
from the 7 Dec entries on.

## What was built

All merged on the interim gates while Neon's quota was out. Each PR has a row
in `neon-deferred-reviews.md`.

| PR | Change | Source |
|---|---|---|
| #359 | iPhone keyboard synced to Hex `49feaee9`, all 26 patches kept | Hex |
| #364 | Bluetooth gap padding to 500 ms, Zoom call no longer takes a concurrent Meet event's title, Music resumes on quit, Helium detected | Hex, Transcripted, Blurt, FluidVoice (behaviour only) |
| #358 | Meeting audio protected when the disk runs low; downloads keep room for recordings | Transcripted |
| #357 | FluidAudio `21da845b`: re-exported Cohere 2.0 models that don't decode garbage on some Neural Engines | FluidAudio |
| #368 | Start tone waits for real audio on Bluetooth mics | Hex |
| #369 | Native script or Roman letters for written dictations | Blurt |
| #365 | Play a transcript line from its timestamp, shortcut labels in the active layout, "weighs £30" | Transcripted, Hex |
| #366 | Short or Detailed meeting summaries, with the writing model shown | Transcripted |
| #367 | Local log of what coding agents read from meetings | Transcripted |
| #374 | Vectorised voiceprint matching, 6.5× faster, same decisions | Transcripted |
| #375 | Review known voices across meetings | Transcripted |

The voice items (#357, #374, #375) ran the meeting voice test before and after
on the same audio, and it gave identical results.

## Routed to owner threads

Overlapping items went to "Names and spelling notes that still slip",
"Nemotron speaker separation for meetings", "Small fixes from the 0.14.0
release check" and "Signal when a background rewrite lands".

## Skipped

- Windows, Linux and Android work, screen capture and annotation.
- Transcripted's hard 16 GB cutoff for the full Cohere model, which would
  reverse VoiceiQ's choice to offer either model.
- Auto-record and automatic deletion of low-speech meetings, which conflict
  with consent and recovery.
- Releases, CI and tooling.

## Checks left for cyron on real devices

- The synced keyboard on a real iPhone: fast two-thumb typing, swiping single
  and doubled letters, its/it's, immediate space, closing quotes and
  predictions with Smart context. On iPadOS 27, the docked keyboard in Notes
  clears the shortcut bar.
- Local Cohere dictation on a real iPhone.
- Music or Spotify resuming after quitting mid-dictation.
- A Meet call in Helium, and a Zoom call during a Meet calendar event.
- A Bluetooth headset, for gap padding and the start tone.
- One Tamil dictation in Roman letters.
- One short and one detailed summary of a real meeting.

## 17:30 IST run

Hex `49feaee9..f6c628d5` (6 commits), audio.cpp `1b2158dc..5c3becb5` (2), and
nothing new elsewhere. Nothing to build:

- Hex `f6c628d5` pads a restarted system-audio stream's break however short.
  VoiceiQ already pads after a restart (`SystemAudioTap.padFrom`), ignoring
  breaks under 50 ms as buffer jitter. WebRTC's echo canceller estimates the
  delay itself, so a sub-50 ms offset doesn't break it. Skipped.
- The other Hex commits change its desktop UI, Nix build and HUD. Skipped.
- audio.cpp added a full-duplex speech model and music precision options,
  neither of which is a dictation model. Skipped.
