# Mac mic key, 2026-12-14

Hex’s session tap identifies the mic key by code 176. VoiceiQ already has a session tap, so the mic key uses its existing shortcut path. The recorder also offers a button because macOS can intercept the key before the window sees it.

Before the rebase, `MicrophoneKeyTests` failed on the old tap for a repeat and a release after rebinding. It passed on `3fff826c`. The Mac mini passed the Core suite (one layout skip) and both unsigned builds. In signed, notarized build 103, the test-mode recorder switched from Fn to Mic key and reset to Fn. The runner restored build 100 and its preferences.

Needs a real-device check (for cyron): press the mic key on a MacBook.
