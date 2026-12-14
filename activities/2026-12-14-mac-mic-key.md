# Mac mic key, 2026-12-14

Hex’s session tap identifies the mic key by code 176. VoiceiQ already has a session tap, so the mic key uses its existing shortcut path. The recorder also offers a button because macOS can intercept the key before the window sees it.

`MicrophoneKeyTests` sends synthetic events through the tap handler. Needs a real-device check (for cyron): press the mic key on a MacBook.
