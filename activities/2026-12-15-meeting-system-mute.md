# Meeting mute on macOS, 2026-12-15

Cyron found that 0.18.0 recorded silence while other apps still heard him.
We resumed the meeting controls from `99001fbc` without its dictation changes.
Dictation keeps its separate warning, so clearing a device mute cannot resize
the dictation Beacon. Meeting listener removal runs on the control queue.

The call's input takes precedence over the default. A name or route match change
invalidates an old click without discarding the last mute reading. A failed
Unmute keeps the local track silent until the same device reports recovery.
Only a click can request a device write. Ending a meeting never restores the mic.

Run `swift test --package-path VoiceIQCore --filter MeetingInputMuteTests` for
simulated devices. On a supported mic, check a second app's meter with audible
input before mute, while muted, after ending the meeting, and after explicit
Unmute. Repeat with the physical switch engaged. A silent virtual input cannot
establish cross-app silence.
