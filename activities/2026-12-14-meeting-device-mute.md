# Mac meeting mic mute

The recording pill used to silence only the recording. A caller could still hear the speaker. The pill and Meetings window now request the input device's main mute control when the recording and active inputs agree. They never change input gain or switch devices.

`MicTap` serializes the request with device moves. The recording stays locally muted even if the driver rejects the request. Core Audio reports property changes without a writer ID. VoiceiQ checks for an initially live mic, a successful write, a prompt notification and a positive readback. Later notifications or a route change revoke permission to clear the mute. Simultaneous identical writes that macOS reports as one change cannot be distinguished.

At `8c198d9e`, all seven `MeetingInputMuteTests` passed with a simulated mic. On the Mac mini, the signed, notarized app showed **Muted in VoiceiQ only** on the pill and in Meetings. Unmuting in Meetings resumed local capture. Both virtual inputs lacked device mute, so this run did not verify silence in another app. DMG creation failed with `Resource busy` after notarization. The recording showed the warning crossing the clock during the resize, so mute changes now skip that animation. A confirmed device mute keeps the 32 pt beacon until hover.

At `af95e912`, both the app and DMG passed notarization. The mute click no longer crossed the clock, but moving the pointer away still slid the warning through the fading clock and briefly showed two mic icons. The muted pill now switches between compact and expanded layouts without sliding. The live pill keeps its animation.

At `3eb90e95`, the signed Mac run showed no overlap or duplicate mic on mute, pointer exit or reentry. Both the app and DMG passed notarization. The release planned as 0.16.1 shipped as 0.17.0 (104) without this feature. The rebase keeps the released Beacon pointer checks. Reverting the feature restores recording-only mute and leaves any existing device mute untouched.
