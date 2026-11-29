# Voice isolation on vs off

Measures whether Settings › Dictation › Voice isolation (Apple voice
processing on the dictation mic) helps enough to turn on by default:
word error rate on noisy speech, capture latency, and failures, through the
installed signed app on a Mac.

## Method

1. `make_clips.py CLIPS 5 10` writes 12 sentences spoken by `say`, each mixed
   with babble (four other voices) and with pink noise at 5 and 10 dB
   speech-to-noise ratio, plus `references.json`.
2. With the signed build in test mode (docs/DEBUG_LOG.md) on a Mac with a
   real microphone, dictate each clip twice, Voice isolation off and on:
   start the dictation, play the clip through a physical speaker about 50 cm
   from the microphone (`afplay`, fixed volume, same position for every
   take), stop it half a second after the clip ends. With the setting off
   the spare graph is warm, as users get it. Do not use a virtual loopback
   (such as Jump Desktop Audio with `eval/live-call/playto.swift`): with
   voice processing on, the Mac mini recorded audio played into both of its
   virtual devices as digital silence, so a loopback measures echo
   cancellation of the injected audio, not noise reduction.
3. Convert each dictation's recorded `audio.caf` to `<clip id>.flac` in an
   `off/` and an `on/` folder, and transcribe both with the same on-device
   model (`eval/hard-audio/ondevice`), so only the capture differs.
4. From the app log, write `takes.jsonl` (fields in `score.py`): the
   `capture start: …ms` and `first buffer: …ms` lines, frames recorded, and
   whether the take failed (no frames, "Mic didn't start", a fallback).
   A fallback ("voice isolation off for … until relaunch") switches that
   input to raw for every later dictation until the app relaunches, so
   relaunch after one, and count an `on/` take only if its `engine running`
   line ends in "voice isolation"; a take recorded raw goes in as failed.
5. `score.py CLIPS/references.json off.json on.json takes.jsonl`.

## Limits

- `say` speech and synthetic noise from a speaker, not a person talking in
  a noisy room; the noise reaches the microphone from the same direction as
  the speech, which is harder for voice processing than real noise.
- Run it on a Bluetooth headset too: voice processing moves it to its call
  profile.
