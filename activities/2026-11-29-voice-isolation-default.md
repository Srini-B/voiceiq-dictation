# 2026-11-29: Voice isolation stays off by default

## Question

Should Settings › Dictation › Voice isolation (Apple voice processing on the
dictation mic) be on by default for dictation and meetings? The bar: at
least as good as off on accuracy, latency and failure risk, with the raw
fallback proven.

## Measured

Mac mini, signed build of #201's head (2c4f2d65) unless noted, test mode,
inputs Jump Desktop Audio and Jump Desktop Microphone (virtual), output the
speakers.

- **Latency.** Voice isolation on, `capture start`: 1827–1916 ms over 7
  dictations, and 1595 ms in the input-equals-output take below; first
  buffer 1608–1929 ms. Off with the warm spare: `capture start` 73–92 ms,
  first buffer 79–100 ms, over 4; off and cold: about 0.3 s. Nothing said
  before capture starts is kept: the input-equals-output take kept 5.62 s
  of a 7.18 s press. #201 removed the idle voice-processing graph (an idle
  one turned other audio down about 30 dB and broke meetings), so every
  dictation with the setting on pays this (#209).
- **Accuracy.** Not measurable on this Mac. With voice processing on, audio
  played into either virtual device recorded digital silence (4 of 4 pilot
  takes). The cause is not established; echo cancellation of the playback
  is one possibility. Without voice processing the same loopback works: a
  meeting's mic track peaked at −8.0 dBFS, and raw dictations through it
  transcribed correctly. There is no other loopback and no real microphone
  on this Mac. The method and the clip generator are in
  `eval/voice-isolation/` for a Mac with a real microphone.
- **Failure risk.** Those silent takes are also failures with no fallback
  (4 of 4, and again after a relaunch): the first-buffer check sees buffers
  arrive and does not look at their level (#213).
- **Fallback.** Not proven. With input and output on one device, voice
  processing started and recorded mostly cancelled audio (speech −35 dBFS,
  peak −25 dBFS) that transcribed as empty; no fallback fired. The one
  fallback that fired ("the mic kept reconfiguring") switched that input
  to raw for later dictations, but the take itself still ended silent.
- **Meetings.** Meetings never run voice processing: the mic is recorded
  raw (`MicTap`) and the far side through a system audio tap. The 30 dB
  drop of the far side (system track peak −37.1 dBFS against −7.2, same
  WAV) was measured on the pre-fix build 26e30dfc, caused by the idle
  graph #201 removed; on 2c4f2d65 with the setting on, meetings measured
  −4.2 dBFS and a full-length mic track. What remains: a meeting started
  during a voice-isolation dictation loses its mic track (#208), which
  default-on would expose every user to.

## Decision

Keep Voice isolation off by default, for dictation and meetings. It fails
the latency measure outright (about 1.9 s against under 0.1 s, with the
leading speech lost), its accuracy gain is unmeasured, it recorded silence
without falling back, and its fallback did not recover audio in the
failures seen. For meetings, #208 would make any meeting started during a
dictation lose its mic track.

Revisit only when all of these hold: the start with the setting on is as
fast as off and loses no speech (#209), the eval shows WER at least as good
on a real microphone and a Bluetooth headset, the fallback recovers the
take in the failures seen (#213), and #208 is fixed.

## Review

Fable 5.2 (judge): see the PR.
