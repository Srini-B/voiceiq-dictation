# 2026-12-07: A denied microphone refuses the dictation at the press

## Why

On the Mac, with microphone access denied in System Settings, a press of the dictation key still ran a whole dictation. The person spoke, the recording held only silence, and only afterwards the `.silent` outcome said "Microphone access is off". They talked for nothing.

The idea comes from Blurt (github.com/AssemblyAI/blurt, MIT), commit `43f6b51`, "Route a denied microphone to setup instead of a red error flash", which refuses the press before it connects. Only the behaviour was taken; no code. Credited in THIRD_PARTY_NOTICES.md under Blurt.

## Change

- `VoiceIQCore/Sources/AudioEngine/MicrophoneAccess.swift` (macOS): `pressBlocker(micStatus:)` returns `offNotice` for `.denied` and `.restricted`, and nil for `.authorized` and `.notDetermined`. Not yet asked must still start, because the first capture is what makes macOS show its prompt. `settingsURL` is Privacy & Security › Microphone.
- `DictationController`:
  - The intent loop refuses a `.begin` right after the screen-locked guard, so nothing records. How it reports the refusal depends on the trigger (see "Bare-modifier triggers" below). A combo or middle-mouse trigger resets the grammar with `engine.resetGrammar()` and reports at once, like the screen-locked guard, so the next press is not read as a stop.
  - `startHandsFree()` (pill dot, menu item, `start-hands-free` URL) checks the same thing before `coordinator.handle(.begin)`. No grammar is armed there, so there is nothing to reset.
  - `reportMicrophoneOff(_:)` shows the notice with the error sound for 5 s, sets the menu bar icon to `.attention` (as the post-dictation path does), and opens the Microphone pane with `NSWorkspace.shared.open`. The app had no shared helper for opening a Settings pane: Onboarding and the Dictation key section each open their URL inline, and `KeystrokeAccess.settingsURL` is the pattern the new constant follows.
  - The `.silent` outcome's notice now reads `MicrophoneAccess.offNotice`, so both say the same words. That path stays for a status the press check lets through.
- docs/design/product-reliability.md, F23: the start check.

## Decisions

- **Error sound.** The press otherwise gives no start tone and nothing is recorded, so the refusal is audible, like the refused paste (`KeystrokeAccess.refusedNotice`). The post-dictation notice stays silent, as before.
- **Settings opens for a meant press.** Opening the pane is the fix, so a press that is really a dictation press goes straight there, as Blurt routes to setup.
- **Meetings unchanged.** A meeting starts through `MeetingHUDController.toggle()` / the meeting offer → `MeetingEngine.startRecording` → `MicTap.start()`, not through `DictationCoordinator` or the intent loop, so it is not the same code path. It does not check the grant at start. That was left alone and is a possible follow-up.
- **Where the pure function lives.** The macOS app target has `testTargets: []` in project.yml, so no test reaches App/Sources. The function sits in VoiceIQCore next to the other audio-device checks (`MacLid`), with `MicrophoneAccessTests` in VoiceIQCoreTests.

## Bare-modifier triggers (PR #300 review)

Codex pointed out that the first version gave feedback too early for a bare-modifier trigger, and it was right. `EventTapEngine` sends `.begin` and `.lockIn` together on modifier-down (`flagsChanged` → `HotkeyProcessor` `.idle + .hotkeyDown`), before it can tell a dictation press from a shortcut such as ⌥-letter. That becomes clear only later: a key typed while the modifier is still held (`keyIsDown`) and within `HotkeyTuning.interruptionWindow` (1 s) of the press makes the grammar send `.abortAccidental`, and the session is cancelled silently. The 40 ms `chordGrace` only delays the start tone. The first version played the error sound, opened Settings and reset the grammar at `.begin`. Once the grammar was idle, the letter no longer reached the chord check, so every ⌥ shortcut with the mic denied flashed the error and opened System Settings. A combo trigger and the middle button send down and up together, and the chord check is skipped for them (`guard trigger.isModifier`), so they keep the immediate refusal.

For a modifier trigger, the press is now still refused at `.begin` (nothing reaches the coordinator), but the grammar session stays open and the report waits in `pendingMicrophoneRefusal`:

- `.abortAccidental` (it was a shortcut): dropped silently. The grammar is already idle.
- `.cancel` (⌘Esc): dropped silently, and still passed on to the coordinator (see the second Codex comment below).
- `.finalize` (the key pressed again): the press was deliberate, so it is reported at once, without a grammar reset (see Neon's Lows below).
- Otherwise, when the 1 s window ends, the grammar is reset and the refusal reported.
- The `.lockIn` that arrives with `.begin` is ignored.

The cost: a tap of a bare modifier with the mic off gets its notice up to 1 s after the press. Before this change it got the notice only after a whole dictation. A release signal would have allowed an earlier report, but it would have needed a new `HotkeyIntent` case and changes in the grammar, the coordinator and the state machine. The decision about mic status is still `MicrophoneAccess.pressBlocker`, so `MicrophoneAccessTests` is unchanged. The deferral is controller state over the event tap and has no pure piece worth testing on its own. The manual steps below cover it.

Correction to the first report: `.lockIn` reaches the intent loop in the same batch as `.begin`, so resetting the grammar does not stop it. The coordinator drops a `.lockIn` it gets while idle, and the loop now skips it while a refusal is pending.
## Neon's Lows on #300 (score 92)

Rebased onto main at `cd87e64f` (#303, #296, #304) first. None of those touched `DictationController.swift`, so the rebase had no conflicts and the guard stays where it was.

- **Key press, then the pill dot within 1 s:** the refusal sounded and opened Settings twice. `startHandsFree()` now settles a pending refusal with `commitMicrophoneRefusal` (one report) instead of reporting again.
- **Deferred refusal at the lock screen:** a refusal that matured after the screen locked played and opened Settings behind it. `reportMicrophoneOff` now returns while the screen is locked (the existing `screenIsLocked` check), which covers the timeout, the second press and hands-free alike. A press at the lock screen was already dropped by the screen-locked guard.
- **Second press wiped a third:** two presses then ⌥-letter within 1 s. The second press (`.finalize`) committed with `resetGrammar()`, which could wipe the `.locked` phase of a third press already in the grammar, so its chord was missed and that shortcut opened Settings a second later. `.finalize` now drops the pending task and reports, with no reset: the grammar is idle after `.finalize` anyway. Only the timeout path resets, since there the grammar's phantom session is still open.
- **Debug audio files:** with `DebugDictationAudioFiles` set, `FileAudioCapture` replaces the mic, so a denied mic must not refuse. `microphoneBlocker` returns nil when that array is non-empty.
- **Stopping a hands-free dictation after the mic is revoked:** the guard skipped the existing refused-begin path, which turns a press into `.finalize` while `.recording`, so the key no longer stopped the dictation. The guard now does not run while the coordinator is `.recording`, and the press stops it as before.

## Second Codex comment: ⌘Esc during a pending refusal

Codex was right. The guard skips only `.recording`, so a modifier press while an earlier dictation is `.finalizing`, `.transcribing` or `.inserting` creates a pending refusal. The grammar is then `.locked`, so a ⌘Esc within the second reaches it as `.escDown` → `.cancel`. The pending branch consumed that `.cancel`, so the transcription went on and could insert text the user had just cancelled. The state machine accepts `.cancel` in `.finalizing` and `.transcribing`, so without the pending refusal the same ⌘Esc would have cancelled it.

The pending branch now drops the refusal and lets `.cancel` continue through the loop (the cancel confirmation, then `coordinator.handle`). `.finalize` had the same flaw in one case: if access came back within the second and a hands-free session started from the pill, the next key press was swallowed and did not stop it. `.finalize` now reaches the coordinator while it is `.warming` or `.recording`, and otherwise reports the refusal as before. A `.begin` falls through to the mic check as before. Only `.abortAccidental` and the `.lockIn` that comes with the refused begin are still consumed.

## Neon's re-review at 944a4543 (82: two Medium, one Low)

Swallowing `.lockIn` and `.abortAccidental` while a refusal is pending is safe only if no live session can start during that time. Three paths broke that:

- **A new `.begin` kept the old refusal (Medium).** The grammar can send a fresh `.begin` while a refusal is pending: after a reset, after the mic was granted, with debug audio files, during a pill-started recording, or after a switch to a combo or mouse trigger. The old timer then ran on: it swallowed the new press's `.lockIn` and `.abortAccidental`, then reset the grammar mid-recording, played the error sound and opened Settings. With a combo trigger the notice came twice. Now `.begin` drops the pending refusal before the mic check, which decides about the new press on its own.
- **A finishing dictation hid the chord (Medium).** `transition(to:)` resets the grammar when any session ends. If an earlier dictation finished between the modifier going down and the letter, the reset closed the refused press's grammar session, so ⌥e sent no `.abortAccidental` and the refusal fired for a shortcut. The terminal reset now skips while a refusal is pending. That grammar session belongs to the refused press, and the timeout path resets it.
- **Hands-free after a quick re-grant (Low).** `startHandsFree()` with the mic allowed again inside the window started a session with the refusal still armed. It now drops the refusal and resets the grammar first.

No test was added: this logic is `DictationController` state over the event tap, in the app target, which no test target reaches.

## Neon's re-review at bf027006 (95, one Low)

Neon confirmed the three fixes. It also confirmed that the 1 s timeout leaves no stuck engine: the timeout resets only the grammar phase, and a later key-up still clears the held keys.

The Low: a press while a hands-free session was still warming got the refusal. The press's check counted only `.recording` as a live session, but the stop path already treated `.warming` as live too. The mic could turn off during warming (for example, "Don't Allow" on the first prompt), and the user could then press the key. The refusal then fired over the session once it started recording. Now a warming session counts as live for both checks. The press goes to the coordinator, which rejects it and resets the grammar.

## Checks

Written in a Linux orb; nothing was compiled or run here. To run on the Mac mini:

- `swift test --package-path VoiceIQCore --filter MicrophoneAccessTests` (`testADeniedOrRestrictedMicRefusesThePress`, `testAGrantedOrUnaskedMicStartsTheDictation`), then the full `swift test --package-path VoiceIQCore`.
- `xcodegen generate` and `xcodebuild build` for the VoiceIQ scheme.

Manual check on the signed, notarized app in test mode (AGENTS.md, docs/DEBUG_LOG.md "Test mode"), holding the app lock:

1. In System Settings › Privacy & Security › Microphone, turn VoiceiQ off.
2. Press the dictation key (default trigger, a bare modifier). Expect within about 1 s: the error sound, the pill notice "Microphone access is off — re-enable it in System Settings → Privacy & Security", the menu bar icon in its attention state, and System Settings opening at Microphone. No listening pill, no start tone.
3. Click the pill dot (hands-free). Expect the same, at once (no chord check there).
4. Open History. Expect no new entry from steps 2 and 3.
5. Press the key again. Expect the same refusal, not a stop. Double-press quickly: expect one refusal at the second press.
6. With the trigger set to Right ⌥ (or whichever modifier is in use), hold it and type a letter, as for a shortcut. Expect the character, no sound, no notice and no Settings window.
7. Set a combo trigger and press it. Expect the refusal at once.
8. Press the modifier, then click the pill dot within 1 s. Expect one refusal, one Settings window.
9. With the mic on, start hands-free from the pill dot, turn the mic off in System Settings, press the key. Expect the dictation to stop.
10. Turn VoiceiQ back on and press the key. Expect a normal dictation.
11. While a long dictation is transcribing, turn the mic off, tap the modifier, then press ⌘Esc within a second. Expect the transcription cancelled and no text inserted.
12. Optional: `tccutil reset Microphone io.blue.voiceiq` and press. Expect the system prompt, not the refusal.
