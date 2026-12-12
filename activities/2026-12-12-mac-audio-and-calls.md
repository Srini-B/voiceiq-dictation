# Mac dictation and call detection, 2026-12-12

In [#364](https://github.com/Srini-B/voiceiq-dictation/pull/364), a Bluetooth call-mode restart motivated the 500 ms limit. At 16 kHz a 285 ms gap needs 4,560 silent frames. The old limit dropped the gap entirely.

Calendar matching now checks the link before accepting a timing-only result. Rejecting a conflict after selecting the candidate keeps two ambiguous events ambiguous. An explicit choice still bypasses automatic matching. Helium uses the existing Chromium detection path.

On quit, waiting for a main-actor callback would block that same callback. Each pause passes its result directly to the next play on the serial script queue. Quitting waits at most 750 ms, including a play already queued by finalization.

On the Mac mini at `3a6f2190`, four regression cases failed with eight assertions. The old code returned zero frames for both 285 and 500 ms, selected another service's event three times, missed Helium and its web app, and returned before playback. The playback test injected player responses around the old asynchronous resume.

At `f86e1857`, the Mac mini ran 661 package tests with no failures. One keyboard layout test skipped. All five targeted tests passed, including the stalled player case in 0.752 seconds. The headset restart still needs a real-device check by cyron.

The signed, notarized build 101 passed Gatekeeper. With both test-mode flags visible, the recording grew from 87,296 to 122,496 bytes before Quit VoiceiQ exited cleanly. This checks quitting during dictation, not live playback. Spotify and Helium were absent. The check avoided importing media into the owner's Music library and adding events to the owner's calendar. The runner restored build 100 and the saved settings, confirmed both test flags were gone, and released the app lock and queue.
