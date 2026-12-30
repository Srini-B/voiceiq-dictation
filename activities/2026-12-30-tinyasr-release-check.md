# TinyASR release check

The 0.32.0 review scored 86/100. Separate call tracks bypassed the gain already applied to mixed calls. Each now uses its own level adjustment before detection and recognition. Mixed calls keep nearby joined tokens with the previous speaker in silent bins. The shared settings keep pack controls available after switching to cloud, and the bundled notices distinguish TinyASR, the kotib.ai Uzbek contribution and Silero VAD.

On the Mac mini, the English/Tamil call test at 1/40 microphone amplitude missed “satellite” before the fix and recovered both languages after it. Five levels from 1/28 to 1/48 showed the same improvement. At 1/512 the English marker still failed: gain is capped at 40×. The other 32 focused tests passed, including all 24 meeting-track tests. Unsigned Mac, iOS device and Simulator builds and the plist check passed. The iOS Simulator cancelled a download and deleted a 39.9 MB pack with TinyASR off. No signed Mac launch or physical iPhone check.
