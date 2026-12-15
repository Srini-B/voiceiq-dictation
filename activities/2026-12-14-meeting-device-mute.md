# Mac recording input warning

## December 15: read-only scope for #409

Neon scored `99001fbc` 82/100 (236,021 tokens). It found three Medium issues: an unreadable mute after a device rename, a call input that differed from the default, and a Beacon that stayed expanded. The release owner deferred device writes until a supported microphone is available for testing. Neither virtual input on the Mac mini exposes the main input mute control.

The cut-back keeps main's local meeting mute and Beacon. A separate warning reads the recording input during dictation and meetings. Reverting it removes only the warning. The earlier checks below cover the discarded write design.

## December 14: device writes (withdrawn)

The recording pill used to silence only the recording. A caller could still hear the speaker. The pill and Meetings window now request the input device's main mute control when the recording and active inputs agree. They never change input gain or switch devices.

`MicTap` serializes requests with device moves. The recording stays locally muted even if the driver rejects the request. Core Audio reports property changes without a writer ID. The indicator distinguishes a write confirmed in this recording from a mute already present or first observed later. It never uses that distinction to restore a device.

At `8c198d9e`, all seven `MeetingInputMuteTests` passed with a simulated mic. On the Mac mini, the signed, notarized app showed **Muted in VoiceiQ only** on the pill and in Meetings. Unmuting in Meetings resumed local capture. Both virtual inputs lacked device mute, so this run did not verify silence in another app. DMG creation failed with `Resource busy` after notarization. The recording showed the warning crossing the clock during the resize, so mute changes now skip that animation. A confirmed device mute keeps the 32 pt beacon until hover.

At `af95e912`, both the app and DMG passed notarization. The mute click no longer crossed the clock, but moving the pointer away still slid the warning through the fading clock and briefly showed two mic icons. The muted pill now switches between compact and expanded layouts without sliding. The live pill keeps its animation.

At `3eb90e95`, the signed Mac run showed no overlap or duplicate mic on mute, pointer exit or reentry. Both the app and DMG passed notarization. The release planned as 0.16.1 shipped as 0.17.0 (104) without this feature. The rebase keeps the released Beacon pointer checks. Reverting the feature restores recording-only mute and leaves any existing device mute untouched.

## December 15: explicit recovery

Neon pass 1 scored `cc43b8ab` 58/100 (146,035 tokens). The release owner confirmed that a mute survives meeting end, device switch, quit and crash. Only a click on **Unmute** for the displayed device may clear it. The recording-start warning now names a muted mic for both meetings and dictation. A refused unmute offers Sound settings. No ownership record survives a recording.

On the Mac mini, six tests failed against `cc43b8ab` with the regression patch. A rapid unmute wrote `[true]` instead of `[true, false]`, a stale action showed `live` instead of `externallyMuted`, and a settled route still showed `differentInput`. The monitor now reads the device on its serial queue at startup, on notifications, after actions and once a second for missing events. It checks the displayed revision before unmuting and compares input UIDs for the recording-only fallback.
