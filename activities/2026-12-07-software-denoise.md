# 2026-12-07: Voice isolation stays off; software denoising rejected; #213 and #208 fixed

## Question

cyron, 29 Nov: when the voice isolation fix lands, can it be on by default?
The bar was a mic start no slower than off, and transcription at least as
good, with the built-in mic, AirPods and a noisy room, in English accents,
Tamil and Tamil-English. If it isn't good enough, could noise reduction be
on by default another way?

## Voice isolation: still off by default

- Mic start, key-down to the first audio: 1324 ms median on, against
  100–125 ms off (signed build, Mac mini, 3 Dec). On 7 Dec, `capture start`
  measured 1330 ms on 0.11.0 and 1363–1412 ms on #305's signed build.
- About 1.0 s of that is Apple's `setVoiceProcessingEnabled(true)`. Doing it
  ahead of time doubles the input's layout for every other app (8 → 8+8
  channels), which emptied meeting mic tracks. So the delay can't be removed
  while Apple's voice processing is used.
- On iPhone, the `.voiceChat` mode that voice processing needs moves AirPods
  to call-quality audio during every dictation.
- Accuracy with voice processing was not measured. That needs a real
  microphone and headset, and the Mac mini has neither. Its virtual inputs
  record zeros under voice processing.

## Software denoising (RNNoise) instead: rejected

`eval/denoise/` runs real recordings from the hard-audio set (US English,
Tamil Nadu English, mixed accents, Tamil) plus 20 Tamil-English sentences
(TTS). Each clip is clean, under four-talker babble at 5 dB, and under pink
noise at 5 dB, raw and after xiph RNNoise. It is transcribed with the app's
parameters through `ASSEMBLYAI_TEST_API_KEY`. English is scored by WER,
Tamil and Tamil-English by CER.

Pre-recorded STT-3.7, all 600 takes:

| Set | Raw | RNNoise |
|---|---|---|
| US English | 5.8% | 35.9% |
| Tamil Nadu English | 9.1% | 21.9% |
| Other accents | 17.3% | 45.8% |
| US English, babble | 7.2% | 93.0% |
| Tamil (CER) | 53.5% | 55.4% |
| Tamil-English (CER) | 56.2% | 53.8% |

STT-3.7-Realtime, 72 pairs (US English and 4 Tamil Nadu clips; the run was
stopped there because AssemblyAI allows about one live stream at a time on
this key): US English 6.4% raw against 35.8% with RNNoise, and babble 9.9%
against 92.0%. The time from key-up to the final transcript was the same
either way, 0.25 s median.

- RNNoise treats background talkers as noise and removes the speech with
  them. Under babble the denoised clips were about 9 dB quieter.
  Transcription also got worse in clean and pink-noise clips.
- It adds no start delay. It costs 3.6% of one CPU core while recording.
- Cost of the eval: $0.42 pre-recorded, $0.22 realtime.

Decision: no default-on noise reduction. STT-3.7 handles noisy raw audio
better than it handles denoised audio.

## #213 and #208, for people who turn Voice isolation on (#305)

- #213: a voice-processing take that delivers only digital silence for its
  first second rebuilds raw in the same take, and that input stays raw until
  relaunch. Signed build on the Mac mini: the fallback fired 1.003 s after
  capture start, with raw audio from about 1.5 s. 0.11.0 recorded zeros to
  the end.
- #208: voice processing is turned off on the stopped engine at once. A
  probe measured 278–293 ms to free the input, which stop() alone left
  doubled for 5 s. MicTap reads only the input's own buffers when a callback
  carries the doubled list.
  - A meeting overlapping a Voice isolation dictation kept 18.8 of 19.1 s of
    mic audio (0.11.0: 9.4 s).
  - A meeting started right after such a dictation kept 20.0 of 20.1 s
    (0.11.0: 15.4 s).
- Neon: 68, 82, 86, then 95 at 756cf5c6. Every finding was fixed.
  `agy usage` was not logged, only `.usage` (r4: 95.7k total tokens).
