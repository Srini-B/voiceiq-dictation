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
  users only: a cold voice-processing start measured 1.8–1.9 s
  (`capture start`) on the Mac mini, against about 0.3 s for a raw one. The
  warm voice-processing start it replaces was not measured. The start sound
  and listening pill come at key-down, before the engine runs, so with the
  setting on a dictation can lose up to about 2 s of speech at its start
  and a short tap can record nothing (#209). Against that, other audio
  ducked 30 dB all day and broken meetings for the same users. Release
  note: Voice isolation delays the start of each dictation by up to about
  2 s.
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

- A meeting started during a voice-isolation dictation loses its mic track.
  Measured: the dictation started 1.9 s before the meeting and stopped 5 s
  into it; the 20.2 s meeting's `mic.caf` held 9.6 s, silent from start to
  end, even after the dictation ended. `MicTap` reads the format once at
  attach and re-attaches only on a rate or channel-count change. Not
  introduced by this change; tracked as #208 (a meeting started within 5 s
  after such a dictation probably fails the same way, not measured).
- With the setting on, a dictation during a meeting records raw but starts
  cold: the pool prewarms with voice processing allowed, so it keeps no
  graph. Left as is.
- iPhone: no spare is prewarmed there, so nothing changes; a dictation during
  an iPhone meeting was not looked at.

## Verification

Signed, notarized build of 2c4f2d65 on the Mac mini, test mode, Voice
isolation on, input Jump Desktop Audio, output the speakers:

- Idle: `prewarm skipped: voice isolation builds its graph at start` and no
  prepared graph. A raw IOProc beside the idle app got 4,620,288 bytes in
  3 s, the 8-channel size (9.2 MB before the fix).
- Meeting with the setting on, a spoken WAV played over the speakers:
  `mic stopped: frames=385530` (24.10 s) for a 24.10 s meeting; system track
  peak −4.2 dBFS, RMS −20.7 dBFS (−37.1 / −52.2 before); transcribed, notes
  written.
- Dictation during a meeting: `engine running (start; hw=48000Hz/8ch,
  device=80)` with no voice isolation, 5.9 s recorded, transcript right;
  the meeting kept its mic (382,458 frames for 23.9 s) and its system track
  (peak −3.0 dBFS).
- Not verifiable on this rig: a voice-isolation dictation of audio played
  into the Jump Desktop loopback records digital silence (−120 dBFS), with
  or without this change; the loopback's own output is part of the
  voice-processing graph, so playback into it is likely cancelled as echo
  (inferred). The raw path through the same loopback recorded and
  transcribed correctly. Capture still ends at the stop press (`tail
  drained … up to key-up`).
- CI: VoiceIQCore tests, Mac and iOS app builds pass.

## Rollback

Revert the PR. With the setting off nothing changes either way.
