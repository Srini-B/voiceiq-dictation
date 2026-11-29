# 2026-11-29: Voice isolation stays off by default

## Question

Should Settings › Dictation › Voice isolation (Apple voice processing on the
dictation mic) be on by default for dictation and meetings? The bar: at
least as good as off on accuracy, latency and failure risk, with the raw
fallback proven.

## Measured

Mac mini, signed build of #201's head (2c4f2d65), test mode, inputs Jump
Desktop Audio and Jump Desktop Microphone (virtual), output the speakers.

- **Latency.** Voice isolation on, `capture start` / first buffer:
  1595–1916 ms, typically about 1.87 s, over 8 dictations. Off with the warm
  spare: 73–92 / 79–100 ms over 4; off and cold: about 0.3 s. Nothing said
  before capture starts is kept: one take kept 5.62 s of a 7.18 s press.
  Since #201 a voice-processing graph is never prepared idle (an idle one
  turned other audio down about 30 dB and broke meetings), so every
  dictation with the setting on pays this (#209).
- **Accuracy.** Not measurable on this Mac. With voice processing on, audio
  played into either virtual device recorded digital silence (4 of 4 pilot
  takes), most likely because the device's own output is part of the
  voice-processing graph and the playback is cancelled as echo; without it
  the same loopback recorded at about −8 dBFS and transcribed. There is no
  other loopback and no real microphone on this Mac. The method and clips
  are in `eval/voice-isolation/` for a Mac with a real mic.
- **Fallback.** Not proven. With input and output on one device, voice
  processing started and recorded mostly cancelled audio (speech −35 dBFS,
  peak −25 dBFS) that transcribed as empty; no fallback fired. The one
  fallback that fired ("the mic kept reconfiguring") switched that input
  to raw for later dictations, but the take itself still ended silent.
- **Meetings.** Meetings record the mic raw (`MicTap`) and the far side
  through a system audio tap. Voice processing turned other audio down
  about 30 dB (system track peak −37.1 dBFS against −7.2 with it off, same
  WAV), so meetings with voice processing would lose the far side. A
  meeting started during a voice-isolation dictation also lost its mic
  track (#208).

## Decision

Keep Voice isolation off by default, for dictation and meetings. It fails
the latency measure outright (about 1.9 s against under 0.1 s, with the
leading speech lost), its accuracy gain is unmeasured, and its fallback did
not recover audio in the failures seen. For meetings it would duck the far
side.

Revisit when #209 makes the start feedback wait for capture (or a warm
start is possible without an idle graph) and the eval has been run on a
real microphone, including a Bluetooth headset.

## Review

Fable 5.2 (judge): see the PR.
