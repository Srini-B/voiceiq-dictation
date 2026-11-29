# Voice isolation on vs off

Measures whether Settings › Dictation › Voice isolation (Apple voice
processing on the dictation mic) helps enough to turn on by default:
word error rate on noisy speech, capture latency, and failures, through the
installed signed app on a Mac.

## Method

1. `make_clips.py CLIPS 5 10` writes 12 sentences spoken by `say`, each mixed
   with babble (four other voices) and with pink noise at 5 and 10 dB
   speech-to-noise ratio, plus `references.json`.
2. With the signed build in test mode (docs/DEBUG_LOG.md), the default input
   a loopback the app records (on the Mac mini, Jump Desktop Audio) and the
   default output a different device, dictate each clip twice, Voice
   isolation off and on: hold the dictation key, play the clip into the
   loopback with `eval/live-call/playto.swift`, release half a second after
   it ends. With the setting off the spare graph is warm, as users get it.
3. Convert each dictation's recorded `audio.caf` to `<clip id>.flac` in an
   `off/` and an `on/` folder, and transcribe both with the same on-device
   model (`eval/hard-audio/ondevice`), so only the capture differs.
4. From the app log, write `takes.jsonl` (fields in `score.py`): the
   `capture start: …ms` and `first buffer: …ms` lines, frames recorded, and
   whether the take failed (no frames, "Mic didn't start", a fallback).
5. `score.py CLIPS/references.json off.json on.json takes.jsonl`.

## Limits

- `say` speech and synthetic noise played digitally into a virtual input,
  not a person in a room with a real microphone; voice processing tuned for
  real microphones may do better or worse there.
- One Mac and one input; no Bluetooth headset, where voice processing also
  moves the headset to its call profile.
