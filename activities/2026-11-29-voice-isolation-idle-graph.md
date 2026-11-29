# 2026-11-29: Voice isolation left meetings with nothing to transcribe

## Report

- 0.8.0 Mac pass 2, signed build of 26e30dfc on the Mac mini (input: Jump
  Desktop Audio, a virtual device). With Settings › Dictation › Voice
  isolation on, two meetings in a row ended as "No speech recorded". The log
  showed `mic stopped: frames=0` and `no speech in recording (mic 0.0s,
  system 0.0–0.6s active)`. With the setting off, the next meeting recorded
  423,760 mic frames and transcribed.
- Present since voice isolation shipped in 0.7.14 (83725ecb). The setting is
  off by default.

## Root cause

- Meetings never run voice processing: the meeting mic is `MicTap`, a raw
  Core Audio IOProc. No dictation used the microphone during either meeting.
- The only voice-processing graph alive was the dictation's spare.
  `WarmEnginePool` keeps one `AudioCaptureEngine` built and prepared while
  the app is idle, and with the setting on, `prewarm()` prepared it with
  voice processing on.
- Measured on the Mac mini with a throwaway probe (an `AVAudioEngine` on the
  default input, prepared or running, with or without voice processing, and
  a raw IOProc beside it). A voice-processing graph changed the input's
  buffers from the 8-channel layout (4.6 MB in 3 s) to one twice the size
  (9.2 MB in 3 s), prepared or running, and still after `engine.stop()`
  while the engine object lived. A raw graph changed nothing. Callbacks did
  not stop in the probe, so the exact way `MicTap` lost every buffer is
  inferred (its format, read once at attach, no longer matched the buffers).
- Ducking, same WAV played over the speakers at 70% volume, system track of
  each meeting: setting off, peak −7.2 dBFS, RMS −22.1 dBFS; setting on,
  peak −37.1 dBFS, RMS −52.2 dBFS. About 30 dB down, below what the no-speech
  check counts as speech. Nothing but the idle prepared spare was running
  voice processing then, so it ducked all other audio while the app sat idle.

## Decision

- Never hold a voice-processing graph idle: `prewarm()` does nothing when the
  next graph would use voice processing, and a dictation with the setting on
  builds its graph at start. This costs the warm start for voice isolation
  users only (building a raw graph measured 75–135 ms on Bluetooth; the
  voice-processing build time is in the Verification section), against
  other audio ducked 30 dB all day and broken meetings.
- A dictation started while a meeting records gets
  `allowsVoiceProcessing = false` from `DictationController`'s audio factory
  and records raw, so it cannot duck the meeting's system track or change
  its mic's buffers.
- Not done: the brief's "abandon voice processing when it delivers no frames
  in the first second or two". That watchdog already exists for dictation
  (`checkFirstBuffer`, 1 s, 3 s on Bluetooth, falls back to raw), and the
  failing meetings never ran voice processing, so it would not have helped.
- Recording still stops at key-up; `stop()` is unchanged.

## Known gaps

- A meeting started during a voice-isolation dictation, or within 5 s after
  it ends (the stopped engine is held 5 s, see `tearDownEngine`), overlaps a
  live voice-processing graph for the rest of that dictation plus 5 s, which
  can be long for a hands-free dictation. What `MicTap` records then is
  unverified: it reads the format once at attach and re-attaches only on a
  rate or channel-count change, so its track may stay empty or come back
  short. Not introduced by this change.
- With the setting on, a dictation during a meeting records raw but starts
  cold: the pool prewarms with voice processing allowed, so it keeps no
  graph. Left as is.
- iPhone: no spare is prewarmed there, so nothing changes; a dictation during
  an iPhone meeting was not looked at.

## Verification

See the PR for the signed-build check on the Mac mini.

## Rollback

Revert the PR. With the setting off nothing changes either way.
