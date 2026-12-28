# Mixed calls after a mute or pause

The third 0.29.1 gate found that a mute could disable noise compensation and let background noise count as owner speech. Estimate the noise fraction of the current mic window and require independent owner and loud pickup evidence for gain correction. A long system pause revealed a second gap: pitched speech above room tone but below the call detector's relative threshold. Count that evidence for labels without changing the call detector.

The first sweep used a 2 dB cap. Stronger background noise exposed its limit, and the fixed margin could erase a genuine 0.8 dB owner lead above the call cutoff. Bound the noise fraction at half power instead and require measured noise to explain the whole relative lead above the cutoff. Keep the fixed margin for quiet words only.

On the Mac mini, run `swift test --package-path VoiceIQCore --filter MeetingTracksTests` with the same test file at each revision. The sweep checks both sides of the speaker decision, including 0, 1 and 21 muted windows crossed with 0, 25 and 75 noise-only windows, owner and listen-only variants, changing speakers, echo gains, harmonics, hum, wind and vowels. These are assertion counts, not distinct calls.

| Revision | Failed assertions | What changed |
|---|---:|---|
| v0.29.0 | 72 | The long-pause opening passed, but all 55 louder owner windows were lost. |
| 200e3e98 | 39 | The long-pause opening fell to 0/50 remote; 12/55 owner windows survived. |
| Per-window correction | 30 | Recovered 50/50 remote and 55/55 owner, plus the long-mute cases. |
| With the pitch gap covered | 0 | All 19 tests passed, including every assertion that passed on the tag. |

The test file SHA-256 was `fcb87df47b4cbe165e30b53023dc35522970c945d643e7c27465760a19a130c2`. Neon also found two older cases outside the mixed comparison. The expanded sweep checks steady noise after a mute with only loud remote speech, and quiet remote words with a silent or overlapping echo-free mic. Apply the same pitch and noise evidence to those labels without applying mixed-call gain to clean overlap. Reverting this PR restores the previous attribution rules without changing stored recordings or settings.

The listen-only sweep (`bb32593d826bae08af70c2824e13df444de37d42aef3a71b79852903697741ab`) exposed 202 failed assertions on v0.29.0 and 28 on ed5dd7d8. Both lost all 80 remote windows in the same 14 cases. A raw-level comparison discarded the measured noise allowance when the owner never spoke alone. Use the loud pickup as the relative reference in those calls. Reserve the fixed quiet-word margin for independent owner evidence. The sweep also crosses 0 and 3 pause windows at −36 and −35 dBFS so the same opening exercises both sides of the detector cutoff.
