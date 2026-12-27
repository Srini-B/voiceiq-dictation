# Mixed echo and playback bounds

The 0.29.1 gate caught an echo loud enough to set its own mic reference. On the release candidate's code, all 40 quiet remote windows went to the mic and both low vowel fixtures lost four seconds. Use mic-only windows to establish owner level and compare raw levels when there's no independent reference. This changes attribution, not call detection or echo cancellation.

Across 100 ms, the weak 120 Hz vowel carried 9% of its energy in the next two harmonics, versus at most 1.1% in the half-wind controls. A 116 Hz vowel put at most 52% into the 120 Hz bin. Using 5% for harmonics and keeping 70% for the fundamental separated both from the pure and half-wind hum controls. The v11 cache is still unreleased.

The original playback calculation ended a 0–4.8 s turn at 5.2 s. Timing from the actual seek to the padded end gives 5.0 s. Six arithmetic checks covered starts at 0, 0.1, 0.2 and 2 s, zero padding and the end of the file. This does not guarantee sample-accurate stopping. Revert the patch to restore the previous heuristics and timer; no recording or voiceprint migration is involved.
