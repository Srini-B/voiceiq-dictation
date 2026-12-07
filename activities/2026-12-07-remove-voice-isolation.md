# 2026-12-07: Voice isolation removed

## Decision

cyron, 7 Dec: "Then remove the isolation and for those who had it on, turn it
off when they install the new update." This followed the findings in
activities/2026-12-07-software-denoise.md:

- Apple's voice processing added about 1.2 s to every mic start.
- On iPhone, it moved AirPods to call-quality audio for every dictation.
- Its accuracy was never shown to be better.
- Software denoising made the word error rate worse, so nothing replaces it.

The change ships in 0.12.0.

## What changed

- **Settings.** The Voice isolation toggle and its "starts a little later"
  alert are gone from Settings › Dictation on Mac and iPhone. The iPhone
  Microphone footer is back to its text from before the feature.
- **Capture.** `AudioCaptureEngine` no longer calls
  `setVoiceProcessingEnabled`. The following code existed only for voice
  isolation, and is deleted with it:
  - the per-input raw fallback
  - the voice-isolation branch in `prewarm` and `start`
  - `DigitalSilenceWatch` and its test (#213)
  - the `voiceProcessingRelease` queue (#208)
  - `allowsVoiceProcessing`, set by the Mac's audio factory during a meeting
- **iPhone session.** `KeepAliveAudio` always uses the `.default` session mode,
  as it did before the feature.
- **Kept.** `MicTap`'s handling of a second buffer stream stays, because a
  call app (WhatsApp, FaceTime) that runs voice processing on the same input
  still causes that stream. The off-main-actor mic start and the dimmed
  waveform until the first audio also stay. A cold Bluetooth start still
  needs both. Only their comments changed.
- **Saved settings.** `voiceIsolation` is no longer read anywhere. On every
  launch, both apps delete the local value (`SettingsSync.start`, before the
  test-mode check). Outside test mode, once iCloud's first download is
  proved, and again on every later iCloud change, they write the synced copy
  `settings.v1.voiceIsolation` as the default, stamped now (or just after the value it replaces, when that device's clock is ahead), unless iCloud
  already holds the default (`SettingsSyncPlan.retirements`). Nothing is
  written before that proof: Neon's first review (74/100, one High) found
  that an earlier write would pass for the download on the next launch and
  let stale settings overwrite newer ones in iCloud. A
  device still on 0.11.0 or earlier sees the newer default and turns the
  setting off, so it does not sync `true` back. Tested in
  `SettingsSyncTests.testARetiredSettingTurnsOffOnAnOlderBuildAndNeverComesBack`.
- **Removed files and notes.** `eval/voice-isolation/` is deleted. The Hex
  voice-isolation attribution is removed from THIRD_PARTY_NOTICES.md. The
  docs (architecture, IOS) describe the removal.

## Issues

No open issue applied only to Voice isolation. #208, #209 and #213 were
already closed.
