# Speaker-only mute, 2026-12-14

The route check runs inside `AudioOutputMute` so immediate, delayed and switched outputs follow the same policy. The original restore path still repays an outstanding mute. Unlike Hex, VoiceiQ skips ambiguous external routes to avoid muting headphones. `SpeakerMuteTests` covers jack, device UID, display, USB and Bluetooth routes.

On December 15, we changed the check to read the full output stream list. Core Audio mutes the whole device, so checking only the first stream could silence headphones on a second stream. The tests cover both orders and an unknown second output. The preference stays on this Mac because it depends on the connected hardware.

The Mac mini ran both route tests on `54d83a9f`. An unconditional mute failed 14 assertions, including the built-in jack, USB headset and mixed outputs in both orders. Both tests passed with the route check. These tests used synthetic routes and did not change the Mac's audio. The rebase onto 0.20.0 left the route code and tests byte-identical.
