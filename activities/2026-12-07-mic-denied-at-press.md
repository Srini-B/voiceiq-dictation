# 2026-12-07: A denied microphone refuses the dictation at the press

## Why

On the Mac, with microphone access denied in System Settings, a press of the dictation key still ran a whole dictation. The person spoke, the recording held only silence, and only afterwards the `.silent` outcome said "Microphone access is off". They talked for nothing.

The idea comes from Blurt (github.com/AssemblyAI/blurt, MIT), commit `43f6b51`, "Route a denied microphone to setup instead of a red error flash", which refuses the press before it connects. Only the behaviour was taken; no code. Credited in THIRD_PARTY_NOTICES.md under Blurt.

## Change

- `VoiceIQCore/Sources/AudioEngine/MicrophoneAccess.swift` (macOS): `pressBlocker(micStatus:)` returns `offNotice` for `.denied` and `.restricted`, and nil for `.authorized` and `.notDetermined`. Not yet asked must still start, because the first capture is what makes macOS show its prompt. `settingsURL` is Privacy & Security › Microphone.
- `DictationController`:
  - The intent loop refuses a `.begin` right after the screen-locked guard and in the same shape: `engine.resetGrammar()`, then `continue`, so the next press is not read as a stop.
  - `startHandsFree()` (pill dot, menu item, `start-hands-free` URL) checks the same thing before `coordinator.handle(.begin)`. No grammar is armed there, so there is nothing to reset.
  - `refuseIfMicrophoneOff()` shows the notice with the error sound for 5 s, sets the menu bar icon to `.attention` (as the post-dictation path does), and opens the Microphone pane with `NSWorkspace.shared.open`. The app had no shared helper for opening a Settings pane: Onboarding and the Dictation key section each open their URL inline, and `KeystrokeAccess.settingsURL` is the pattern the new constant follows.
  - The `.silent` outcome's notice now reads `MicrophoneAccess.offNotice`, so both say the same words. That path stays for a status the press check lets through.
- docs/design/product-reliability.md, F23: the start check.

## Decisions

- **Error sound.** The press otherwise gives no start tone and nothing is recorded, so the refusal is audible, like the refused paste (`KeystrokeAccess.refusedNotice`). The post-dictation notice stays silent, as before.
- **Settings opens at once.** Opening the pane is the fix, so the press goes straight there, as Blurt routes to setup.
- **Meetings unchanged.** A meeting starts through `MeetingHUDController.toggle()` / the meeting offer → `MeetingEngine.startRecording` → `MicTap.start()`, not through `DictationCoordinator` or the intent loop, so it is not the same code path. It does not check the grant at start. That was left alone and is a possible follow-up.
- **Where the pure function lives.** The macOS app target has `testTargets: []` in project.yml, so no test reaches App/Sources. The function sits in VoiceIQCore next to the other audio-device checks (`MacLid`), with `MicrophoneAccessTests` in VoiceIQCoreTests.

## Checks

Written in a Linux orb; nothing was compiled or run here. To run on the Mac mini:

- `swift test --package-path VoiceIQCore --filter MicrophoneAccessTests` (`testADeniedOrRestrictedMicRefusesThePress`, `testAGrantedOrUnaskedMicStartsTheDictation`), then the full `swift test --package-path VoiceIQCore`.
- `xcodegen generate` and `xcodebuild build` for the VoiceIQ scheme.

Manual check on the signed, notarized app in test mode (AGENTS.md, docs/DEBUG_LOG.md "Test mode"), holding the app lock:

1. In System Settings › Privacy & Security › Microphone, turn VoiceiQ off.
2. Press the dictation key. Expect at once: the error sound, the pill notice "Microphone access is off — re-enable it in System Settings → Privacy & Security", the menu bar icon in its attention state, and System Settings opening at Microphone. No listening pill, no start tone.
3. Click the pill dot (hands-free). Expect the same.
4. Open History. Expect no new entry from steps 2 and 3.
5. Press the key again. Expect the same refusal, not a stop.
6. Turn VoiceiQ back on and press the key. Expect a normal dictation.
7. Optional: `tccutil reset Microphone io.blue.voiceiq` and press. Expect the system prompt, not the refusal.
