# Slack clips and huddles, 2026-12-21

Slack desktop takes the microphone for audio clips as well as huddles. Hex `1cee2940` waits longer before offering to record. VoiceiQ uses its existing voice-note rule instead. On macOS 14.2 and later, Slack must capture and play audio. A silent huddle can take longer to trigger the offer, and unrelated Slack playback can still trigger it during a clip. Older systems report only global microphone use.

The Mac mini has no Slack installation or designated test huddle. The synthetic check covers microphone-only capture, capture with playback, unavailable per-app state and a Zoom control. A live huddle still needs verification.
