# Only a focused password field blocks dictation, 3 Dec 2026

cyron (0.9.0): dictation refused to start in ordinary fields, saying another app had secure input on.

## Cause

Begin, insert, drafts and screen context all asked `IsSecureEventInputEnabled()`. That flag is system-wide. It stays on while any app holds it (Terminal's Secure Keyboard Entry, a password manager, a stuck loginwindow), whatever field the user is in. The refusal also named the wrong app: the window server's `kCGSSessionSecureInputPID` reported the frontmost app (TextEdit), not the background process holding secure input.

## Change (#252)

`PasswordField` replaces `SecureInput`. It reads the focused element, and only an element whose AX role or subrole is `AXSecureTextField` counts (`NSSecureTextField`, a web `<input type=password>`). The system-wide flag no longer blocks anything. The "<app> has secure input on" coaching (`holder()`, `advice()`) is gone.

A real password field still refuses ("Can't dictate into a password field"). Dictating there would send the password to AssemblyAI and the writing model and keep it in History, which syncs to iCloud. The writer also reformats text, so a dictated password would rarely be right.

## Verified on the Mac mini (signed, notarized branch build, test mode)

Secure input was held by a background process calling `EnableSecureEventInput()`. Dictation was driven by posted fn presses and `DebugDictationAudioFiles`.

- Installed 0.9.0, TextEdit: refused (`begin refused: secure input held by TextEdit`). This is the bug.
- Branch, TextEdit: `inserted via AX`.
- Branch, Safari `<input type=text>`: Accessibility write not applied, then `⌘V posted` under secure input. The text landed and the clipboard was restored.
- Branch, Safari `<input type=password>`: `begin refused: a password field is focused`. Nothing was typed, and the clipboard was untouched.
- `scripts/test.sh`: 447 tests, 0 failures. CI green on 71bf93e4.

## Known limitation

While another app holds secure input, event taps see no keyDown events. fn and other modifier triggers (flagsChanged) still start and stop dictation. ⌘Esc cancel, combo-key triggers and Press Return after paste do not reach VoiceiQ until the holder lets go. Before this change, dictation did not start at all in that state.

## Leftover

The test run's Keychain item `io.blue.voiceiq.test:/Users/Shared/pwtest-data` (device-only, test service) could not be deleted with `security delete-generic-password` on the Mac mini.
