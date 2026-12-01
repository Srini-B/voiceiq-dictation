# Start tone waits for the microphone's first audio (2026-12-01)

On the Mac the start tone played 40 ms (`chordGrace`) after every key press, whether or not the microphone had started. The audio engine starts on each press, and on a Bluetooth mic that can take hundreds of ms, so the tone said "speak" before capture ran and the first word could be lost.

Hex (anomalyco/hex `a270d1a3`, MIT) now plays its start tone only once the microphone delivers its first audio. It also found that opening the tone's output at the same moment as a Bluetooth mic held the mic back. VoiceiQ takes the idea only; no Hex code was adapted, so THIRD_PARTY_NOTICES.md is unchanged.

What changed, all in `App/Sources/DictationController.swift`:

- `.warming` no longer calls `playStart(after:)`. It records the press time in `startTonePressedAt`, which means a tone is waiting.
- A new subscription to `coordinator.$audioFlowing` (set by the capture's `onFirstAudio`) plays the waiting tone with `playStart(after: max(0, chordGrace - elapsed))` and clears the wait. A chord inside the 40 ms still stays silent.
- Every state that runs `cancelPendingStart` (all but `.warming` and `.recording`, including `.cancelled`, which also runs `retractStart`) clears the wait, so a cancel, chord, stop or failure before the first audio plays no tone.
- The `audio` log gets `start tone: N ms after press`, next to the existing `first buffer: N ms after start` line.

Other sounds are unchanged.

### Mute other audio after the tone (Codex review)

With `muteOtherAudioWhileDictating` on (the default), `.recording` mutes the whole default output, earcons included. `.recording` arrives as soon as `capture.start` returns (`.engineStarted`, synchronous), and `audioFlowing` reaches the sink later through a main-actor task, so the mute came first and the tone was never heard.

- `.recording` with a tone still waiting (`startTonePressedAt != nil`) sets `muteAfterStartTone` instead of muting. The `$audioFlowing` sink, after `playStart`, mutes in one deferred task after the grace plus the start sound's duration (`playStart(after:)` now returns it) plus 50 ms. If no sound plays after all (players not yet loaded), it mutes at once.
- With no tone waiting, `.recording` mutes at once, as before. That covers sounds off (`.warming` now sets `startTonePressedAt` only when `earcons.enabled`) and a tone that already played. A second `.recording` (the lock) leaves a deferred mute be.
- Leaving `.recording` (the branch that unmutes) clears `muteAfterStartTone` and cancels the deferred task; so does `prepareForTermination`. A chord or cancel before the tone finishes therefore takes the tone back (`retractStart`) and never mutes afterwards, so the output is not left muted. The meeting and settings checks are unchanged.

## Test

No automated test. The decision lives in `DictationController`, which is AppKit app code (HUD, `EarconPlayer`, event tap) and is not in any test target; VoiceIQCore holds only the coordinator, whose `audioFlowing` already has tests (`DictationCoordinatorTests`). Moving the decision into VoiceIQCore only to test it would add an abstraction the change does not need.

Checked in the orb: `swiftc -parse` on the changed files. CI builds the app.

Manual check on the Mac mini with the signed, installed build (follow AGENTS.md: app lock, Sparkle off, debug log on):

1. Built-in mic: press and hold the dictation key. The tone sounds right away, and the debug log shows `start tone:` about 40-60 ms after press, after a `first buffer:` line.
2. AirPods as input: press and hold. The tone comes noticeably later, and `start tone:` follows `first buffer:` in the log, with a press-to-tone delay about equal to the first-buffer time. Speak on the tone; the first word is in the transcript.
3. Chord: press the key together with another key (a shortcut) within 40 ms. No tone, as before.
4. Quick tap or cancel (Esc) before the mic starts on AirPods: no tone, and no tone later.
5. With "Mute other audio while dictating" on and music playing: press and hold, on the built-in mic and on AirPods. The tone is heard, and the music goes quiet right after it.
6. Same, cancel (Esc) or release within the tone: the music keeps playing (or comes back) and stays audible after.
7. Sounds off: the music goes quiet as soon as recording starts.
