# Mac meeting mic mute for 0.17.0

The recording pill used to silence only the recording. A caller could still hear the speaker. The pill and Meetings window now request the input device's main mute control when the recording and active inputs agree. They never change input gain or switch devices.

`MicTap` serializes the request with device moves. The recording stays locally muted even if the driver rejects the request. Core Audio reports property changes without a writer ID. VoiceiQ checks for an initially live mic, a successful write, a prompt notification and a positive readback. Later notifications or a route change revoke permission to clear the mute. Simultaneous identical writes that macOS reports as one change cannot be distinguished.

`MeetingInputMuteTests` exercise the device writes with a simulated mic. The signed Mac check and PR gates are separate from the 0.16.1 release and #403. Reverting this feature restores recording-only mute and leaves any existing device mute untouched.
