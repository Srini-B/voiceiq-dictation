# Mixed echo and playback bounds

The 0.29.1 gate caught an echo loud enough to set its own mic reference. On the release candidate's code, all 40 quiet remote windows went to the mic and both low vowel fixtures lost four seconds. Use mic-only windows to establish owner level and compare raw levels when there's no independent reference. This changes attribution, not call detection or echo cancellation.

The signed Mac check used mock words and real mixing with 10.06 dB residual echo. It credited all 40 opening windows to Speaker 1, played the system track and measured 4.234 s for a 4.2 s target. Two delayed 300 ms echoes still fooled the first revision into treating the mic as the source. Exclude tails after quiet system speech too, without ducking the mix there.

Across 100 ms, the weak 120 Hz vowel carried 9% of its energy in the next two harmonics, versus at most 1.1% in the half-wind controls. A 116 Hz vowel put at most 52% into the 120 Hz bin. Using 5% for harmonics and keeping 70% for the fundamental separated both from the pure and half-wind hum controls. The v11 cache is still unreleased.

The original playback calculation ended a 0–4.8 s turn at 5.2 s. Timing from the actual seek to the padded end gives 5.0 s. Six arithmetic checks passed, but two fresh launches still played 4.394 s for a 4.2 s target. Schedule only the requested frames instead of relying on a timer to stop the file. A completion from a previous sample cannot stop the current one.

The softer-owner and broadband echo tests initially credited all 80 and 35 remote windows respectively to the mic. Bound the adjustment by the whole mic speech level and exclude strong system noise even without pitch. Revert the patch to restore the previous heuristics and timer; no recording or voiceprint migration is involved.
