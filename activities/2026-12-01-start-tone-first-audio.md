# Start tone waits for the microphone's first audio (2026-12-01)

On the Mac the start tone played 40 ms (`chordGrace`) after every key press, whether or not the microphone had started. The audio engine starts on each press, and on a Bluetooth mic that can take hundreds of ms, so the tone said "speak" before capture ran and the first word could be lost.

Hex (anomalyco/hex `a270d1a3`, MIT) now plays its start tone only once the microphone delivers its first audio. It also found that opening the tone's output at the same moment as a Bluetooth mic held the mic back. VoiceiQ takes the idea only; no Hex code was adapted, so THIRD_PARTY_NOTICES.md is unchanged.

What changed:

- `.warming` no longer calls `playStart`. With sounds on, it marks a tone as waiting, with the press time from `ProcessInfo.processInfo.systemUptime`.
- A new subscription to `coordinator.$audioFlowing` (set by the capture's `onFirstAudio`) plays the waiting tone with `playStart(after: max(0, chordGrace - elapsed))`, once the session is in `.recording` and `coordinator.audioFlowing` is true. A chord inside the 40 ms still stays silent.
- Leaving `.recording` clears the wait, and every state that runs `cancelPendingStart` (all but `.warming` and `.recording`, including `.cancelled`, which also runs `retractStart`) drops a tone still in its grace, so a cancel, chord, stop or failure before the first audio plays no tone.
- The `audio` log gets `start tone: N ms after press` when a tone is scheduled, next to the existing `first buffer: N ms after start` line.

### Mute other audio after the tone (Codex review)

With `muteOtherAudioWhileDictating` on (the default), `.recording` mutes the whole default output, earcons included. `.recording` arrives as soon as `capture.start` returns (`.engineStarted`, synchronous), and `audioFlowing` reaches the sink later through a main-actor task, so the mute came first and the tone was never heard.

The decision is a pure value type, `StartToneMute` (`VoiceIQCore/Sources/SessionCoordinator`, next to `CancelConfirmation`); `DictationController` keeps the side effects.

- `.recording` while a tone waits or sounds does not mute; it records that a mute is due after the tone. With no tone (sounds off, or the tone already ended) it mutes at once, as before. The meeting and settings checks are unchanged.
- `EarconPlayer.playStart(after:onPlayed:)` calls back on the main actor once `play()` has returned, with the sound's length, or nil when `play()` failed or a cancel dropped the tone. The first `play()` on a new route can block 45-475 ms, so the wait starts there, not when the tone is scheduled. The controller then waits the length plus 50 ms in one `deferredMute` task, and mutes only if `StartToneMute` says the mute is still due for that session, the session still records, the setting is still on and no meeting records. A tone that was not scheduled at all (players not loaded) mutes at once.
- Leaving `.recording` (the branch that unmutes) resets `StartToneMute` and cancels the task; `prepareForTermination` cancels it too. A chord or cancel before the tone finishes takes the tone back (`retractStart`) and never mutes afterwards. A late callback from an earlier session is ignored by its session number.

### Lock sound removed (Neon review)

`HotkeyProcessor` always emits `[.begin, .lockIn]`, and `DictationCoordinator` applies the pending lock right after `.engineStarted`, so every Mac session goes `.recording(false)` → `.recording(true)`. `transition` played `lock.wav` on that step. On main, with the mute setting off, that already played the lock sound on every dictation, right after the start tone (with the mute on, the mute hid it). With the mute now deferred it would sound every time, open a player on the main thread while a Bluetooth mic starts, and sound even for a chord abort. The call, `previousState` (used only for it), the `.lock` earcon, `lock.wav` and its generator entry are gone; iOS never used it.

## Test

`StartToneMuteTests` (VoiceIQCoreTests): sounds off mutes at `.recording`; a waiting tone defers the mute until it ends; no mute when none is due; the lock's `.recording` does not mute over a pending deferral; leaving recording clears everything; first audio after leaving does nothing; an earlier session's tone ending does nothing.

Checked in the orb: `swiftc -parse` on the changed files, and the tests in a Linux harness (`.amp/in/orb-backup/start-tone-mute-harness`) that builds `StartToneMute.swift` and the test file alone. CI builds the app and runs the package tests.

Manual check on the Mac mini with the signed, installed build (follow AGENTS.md: app lock, Sparkle off, debug log on). The dictation key toggles: press to start, press again to stop, ⌘Esc to cancel.

1. Built-in mic: press the dictation key. One tone sounds right away, with no lock sound after it, and the debug log shows `start tone:` about 40-60 ms after press, after a `first buffer:` line.
2. AirPods as input: press. The tone comes noticeably later, and `start tone:` follows `first buffer:` in the log, with a press-to-tone delay about equal to the first-buffer time. Speak on the tone; the first word is in the transcript. Press again to stop.
3. Chord: press the key together with another key (a shortcut) within 40 ms. No tone, as before.
4. On AirPods, press, then ⌘Esc before the mic starts: no tone, and no tone later.
5. With "Mute other audio while dictating" on and music playing: press, on the built-in mic and on AirPods. The tone is heard in full, and the music goes quiet right after it.
6. Same, then ⌘Esc (or press again to stop) while the tone sounds: the music keeps playing and stays audible after.
7. Sounds off: the music goes quiet as soon as recording starts, and no tone plays.
