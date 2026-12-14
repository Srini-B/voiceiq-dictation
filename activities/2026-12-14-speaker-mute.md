# Speaker-only mute, 2026-12-14

The route check runs inside `AudioOutputMute` so immediate, delayed and switched outputs follow the same policy. The original restore path still repays an outstanding mute. Unlike Hex, VoiceiQ skips ambiguous external routes to avoid muting headphones. `SpeakerMuteTests` covers jack, device UID, display, USB and Bluetooth routes.
