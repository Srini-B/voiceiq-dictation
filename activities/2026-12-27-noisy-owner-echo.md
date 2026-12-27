# Quiet echo with mic noise

The second 0.29.1 release check found a mixed call where the owner spoke after the remote speaker. With −50 dBFS mic noise, a numerical check put the corrected echo 0.026 to 0.173 dB above the remote voice. The clean control stayed just below it. The test covers both −22 and −18 dBFS owner speech, with and without noise, and checks the final owner words too.

Leave 1 dB of margin when the attribution comparison boosts the mic. Stop the fixed margin at zero. A fixed 2 dB would erase the 1.98 dB lead of an independent owner in the previous gate. Instead, where a lower noise bed and loud mic pickup during far-side speech support it, account for noise power even across zero. The −42 dBFS noise case needed up to 1.63 dB and the amplified mic cases needed only 0.06 dB. Clean checks straddle the +0.5 and −6 dB correction boundaries by 0.25 dB.

The sole 300 ms pause can contain echo. Both a broadband tail and a tone below the pitch threshold fooled a pause-only estimate. Use the fifth percentile of second-difference power across non-muted windows so noise must persist through speech too. A single muted window defeated the minimum. Reject correlated differences to keep strong harmonics from counting as noise. This changes no audio samples, call detection, clean-mic overlap or stored data. Reverting restores the earlier comparison.
