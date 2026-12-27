# Quiet echo with mic noise

The second 0.29.1 release check found a mixed call where the owner spoke after the remote speaker. With −50 dBFS mic noise, a numerical check put the corrected echo 0.026 to 0.173 dB above the remote voice. The clean control stayed just below it. The test covers both −22 and −18 dBFS owner speech, with and without noise, and checks the final owner words too.

Leave 1 dB of margin only when the attribution comparison boosts the mic. Stop at zero so a small boost cannot turn into attenuation. This changes no audio samples, call detection, clean-mic overlap or stored data. Reverting restores the earlier comparison.
