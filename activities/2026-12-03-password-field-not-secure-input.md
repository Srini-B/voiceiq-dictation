# Only a focused password field blocks dictation, 3 Dec 2026

cyron (0.9.0): dictation refused to start in ordinary fields, saying another app had secure input on.

## Cause

Begin, insert, drafts and screen context all asked `IsSecureEventInputEnabled()`. That flag is system-wide. It stays on while any app holds it (Terminal's Secure Keyboard Entry, a password manager, a stuck loginwindow), whatever field the user is in. The refusal also named the wrong app: the window server's `kCGSSessionSecureInputPID` reported the frontmost app (TextEdit), not the background process holding secure input.

## Change (#252)

`PasswordField` replaces `SecureInput`. It reads the focused element, and only an element whose AX role or subrole is `AXSecureTextField` counts (`NSSecureTextField`, a web `<input type=password>`). The system-wide flag no longer blocks anything. The "<app> has secure input on" coaching (`holder()`, `advice()`) is gone.

A real password field still refuses ("Can't dictate into a password field"). Dictating there would send the password to AssemblyAI and the writing model and keep it in History, which syncs to iCloud. The writer also reformats text, so a dictated password would rarely be right.

## Neon review (62/100 at 4237405) and fixes

- Focus moving to a password field during insertion: Accessibility now checks role and subrole and answers `.passwordField` before its focus checks (no copy), and guard 2 runs again before the paste and typing tiers.
- Fail-open cases: `PasswordField` walks up to four parents; the system's password sheet (`com.apple.SecurityAgent`) and password managers in front count as a password field; with secure input on, a focus that can't be read or is only a window or app (a Chromium app before its tree is built) counts too, and that app is woken so the next press can tell. With secure input on, apps are woken on activation. Trade-off: a VM or remote desktop that reports only its window refuses while another app holds secure input.
- Field text: the focused-field capture, the learning snapshot and the draft no longer read a password field's text.
- Screen context uses the same check and list.
- A coordinator test for the refusal; History and Settings say "password field".

## Neon re-review (76/100 at 8154e19) and fixes

- After the Accessibility attempt, a pending draft paste is waited out and guard 2 runs before guard 1, so a switch to a password field or manager is refused, not copied. A `.focusElsewhere` answer and a stopped typed insert also refuse, without a copy, when a password field is focused.
- A field of a password manager or the system's password sheet counts by the focused element's app, so a floating panel that doesn't change the frontmost app is caught.
- The check reads each level once, stops at the first element that doesn't answer, and stops at a window or web area.
- `fitted()` and the paste read-back don't read a password field.
- The waker records an app only after the wake succeeds and only with Accessibility granted, and now wakes Chromium channels and forks too.
- Not changed, by decision: a terminal's own `sudo`/ssh prompt isn't told apart (refusing terminals under secure input would refuse cyron's case); an unwoken Chromium app that reports a group or web area rather than its window isn't failed closed (terminals, VMs and remote desktops report those and take dictation).
- A coordinator test for a password field at insert time.

## Neon third round (88/100 at 42b3b61) and fixes

- The check no longer shortens the messaging timeout of the element it is given, only of the ancestors it walks: the Accessibility write and the learning snapshot keep their own, so a slow field doesn't time out and get the text pasted a second time.
- Installed browser web apps (a browser's bundle ID as prefix) are woken too.
- The walk doesn't read a parent it won't check.

## Neon fourth round (93/100 at 47510e1, no High or Medium)

- One Low fixed: the system-wide element's timeout is the process default, so the check puts it back to 0 after its lookup, and the Accessibility write sets 1.5 s on its own element.

## Unreadable focus no longer refused (Mac mini, 1ad6481)

The re-run on the signed 1ad6481 build passed TextEdit, Safari (text field in, password field refused) and Chrome's password field, but refused every press in Chrome's text field: Chrome 156 answers `AXFocusedUIElement` with -25212, `AXManualAccessibility` with -25205 (unsupported), and builds its page tree only under `AXEnhancedUserInterface`, which makes it animate window moves (docs/MEETINGS.md). With secure input held elsewhere, the fail-closed rule from Neon's first review therefore refused all of Chrome, which is cyron's bug again. That rule is removed: a focus that can't be read is not a password field, and `IsSecureEventInputEnabled()` is no longer read at all. The activation-time wake and the waker changes that served only that rule are reverted. Trade-off: a password field in an unwoken Chrome page isn't caught; cyron asked to be allowed to dictate even into password fields.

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

## Verified again at 202db3a (Mac mini, signed build, secure input held by a background process)

- 454 tests, 0 failures; release build notarized.
- TextEdit inserted via Accessibility; Safari's text field by ⌘V with the clipboard restored; Safari's password field refused, nothing typed or copied.
- Chrome 156, freshly relaunched: the text field inserted on the first press by ⌘V. The password field took the text (the trade-off above).
- With `AXEnhancedUserInterface` on, Chrome's password field was refused; switched off, its page tree closed at once and the field took dictation again.
- Neon: 95/100 at 202db3a, no High or Medium.
