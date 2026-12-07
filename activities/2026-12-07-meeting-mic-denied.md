# 2026-12-07: A denied microphone refuses a meeting at the start

## Why

#300 (activities/2026-12-07-mic-denied-at-press.md) made a dictation start refuse at once when the microphone is denied. Its "Meetings unchanged" note left meetings as a follow-up. This is that follow-up: what a meeting does today when it starts with the mic denied, and the fix.

## What the code did (origin/main `5670da38`)

Every Mac start ends in `MeetingEngine.startRecording` (VoiceIQCore/Sources/MeetingEngine/MeetingEngine.swift:303):

- Option-M: `DictationController.registerGlobalShortcuts` (App/Sources/DictationController.swift:735) → `MeetingHUDController.toggle()` (App/Sources/MeetingHUDController.swift:94) → `MeetingEngine.toggleRecording()` (MeetingEngine.swift:269) → `startRecording(source: detectedSource)`.
- Record in the Meetings window: the sidebar button and the empty-state button (App/Sources/Windows/MeetingsView.swift:116 and :52) → `toggleRecording()`.
- Record on the call offer: `.pillMeetingAccepted` → `MeetingHUDController.accept()` (MeetingHUDController.swift:123) → `acceptDetectedCall()` (MeetingEngine.swift:277).
- Join and Record: the Meetings card (`NextMeetingCard`) and the menu item (App/Sources/StatusItem/StatusItemController.swift:270 → `DictationController.joinMeeting`, :578) → `MeetingEngine.join` (App/Sources/Windows/NextMeetingCard.swift:73), which calls `startRecording(event:joining:)` and then opens the call link.
- Nothing starts a meeting on its own. `CallDetector` only offers (`onCallDetected`, MeetingEngine.swift:23, and `detected`, :614–630), and the calendar only fills the card. The `voiceiq://` URL commands (App/Sources/AppDelegate.swift:149–175) have no meeting command, and the agent API (VoiceIQCore/Sources/AgentAccess/AgentAPI.swift:232–241) only reads.

None of these paths read the microphone grant. `startRecording` creates the meeting folder and starts `MicTap`, then `SystemAudioTap` (:325–326).

**Denied or restricted.** `MicTap.start()` (MicTap.swift:76) opens a Core Audio IOProc on the input device. Nothing in it can fail for TCC: the format read and `AudioDeviceStart` (:126) talk to the HAL, and macOS gives an app without the grant zeroed input, as the dictation path saw before #300 (its `.silent` outcome). So the mic track records silence for the whole meeting. The system tap needs Screen & System Audio Recording, not the microphone, so `system.caf` records the call. Inferred from the code and #300; not run on a Mac here.

- Visible: the pill shows the recording clock (`.meetingRecording`) with a flat mic meter. No notice.
- At stop (:346): `process` (:454) measures both tracks. With call audio, it transcribes the far side alone: no "You" lines, and the notes miss everything the owner said, including the owner's own tasks. With no call audio (a room recorded by hand), `guard mic.hasSpeech || system.hasSpeech` (:459) saves a done meeting titled "No speech recorded".
- No hang: a detected call still ends through `watchForCallEnd` (the system track carries the sound), and Stop works as usual.
- No retry loop: an offer is made once per call (`CallDetector.onChange` fires on a change only, CallDetector.swift:57–62), and nothing auto-starts.

**Not yet asked.** The same start runs. The first capture is what raises macOS's prompt. Allow lets the mic through from then on. Don't Allow leaves the rest of the meeting as above. In practice onboarding asks for the mic before any meeting, so this is rare.

**iPhone and iPad.** Meetings record there too (iOS/App/Sources/Views/HomeView.swift:171 and Views/MeetingsView.swift:350 → `AppModel.startMeeting`). That path already refuses: `guard AVAudioApplication.shared.recordPermission == .granted` (iOS/App/Sources/AppModel.swift:558) shows `showSetupProblem()` (:417). Not yet asked requests access there, and denied shows the banner and the keyboard setup page. No change on iOS. The banner says "to dictate" for a meeting too. That wording is pre-existing, and it is noted here only as a possible follow-up.

## Decision

Refuse every Mac meeting start with the mic denied or restricted. Save nothing, and say why with #300's notice.

- **Manual starts** (Option-M, Record, Join and Record) go through this. A meeting with no microphone track looks like it is recording, then gives notes without the owner. That is the silent failure #300 removed from dictation.
- **The call offer.** There is no auto-start. Detection only offers, and Record on the offer is a click like the others, so it gets the same refusal. A call-audio-only recording was considered and rejected. The far side alone has value as a transcript, but the notes are written as if the owner said nothing: decisions and actions lose half the conversation. The owner would learn this only from the notes, after the call. Asked plainly, the owner can fix the grant in seconds while the offer's call is still under way, then press Option-M. Accepting closes the offer (`.callDetected` → `.idle`), and since `CallDetector` reports a call only once, the same call is not offered again. Nothing retries.
- **Not yet asked** still starts, as in #300, so macOS shows its prompt.
- **Join and Record** doesn't open the call link after a microphone refusal (changed after Neon's second review, below). A capture failure still opens it.

## Change

- `MeetingEngine.startRecording` (macOS): right after the "already recording" guard, `MicrophoneAccess.pressBlocker(micStatus: microphoneStatus())`. On a notice it logs "meeting not started — microphone access is off", moves an offered call to `.idle`, calls the new `onMicrophoneOff` with the notice, and returns before any folder exists. `microphoneStatus` is an internal closure (default `AVCaptureDevice.authorizationStatus(for: .audio)`) so the test can set it.
- `DictationController` sets `meetings.onMicrophoneOff` to `hud.show()` followed by the existing `reportMicrophoneOff`. That is #300's notice, error sound, attention icon and Microphone pane, and nothing is shown behind the lock screen. `hud.show()` is there because a start from the Meetings window or the menu works without Accessibility, where the pill is hidden. The recording path shows the pill for the same reason. The log line in `reportMicrophoneOff` now reads "start refused" instead of "dictation refused", since meetings use it too.
- No new wording: the notice is `MicrophoneAccess.offNotice`.
- Test: `MicrophoneAccessTests.testADeniedMicStartsNoMeeting`. A denied and a restricted status each leave the engine `.idle`, report `offNotice`, and save no meeting.
- Docs: docs/MEETINGS.md "Microphone off"; docs/design/product-reliability.md F23.

Not changed: `MicTap`, `SystemAudioTap`, `CallDetector`, and every file the meetings thread owns. The mic being turned off during a meeting is also not changed. It still records silence from then on, which is a separate case.

## Checks

Written in a Linux orb. Nothing was compiled or run here. To run on the Mac mini:

- `swift test --package-path VoiceIQCore --filter MicrophoneAccessTests`, then the full `swift test --package-path VoiceIQCore`.
- `xcodegen generate` and `xcodebuild build` for the VoiceIQ and VoiceIQiOS schemes.

Manual check on the signed, notarized app in test mode (AGENTS.md, docs/DEBUG_LOG.md "Test mode"), holding the app lock:

1. In System Settings › Privacy & Security › Microphone, turn VoiceiQ off.
2. Press Option-M. Expect the error sound, the pill notice "Microphone access is off — re-enable it in System Settings → Privacy & Security", the attention icon, and System Settings at Microphone. No recording pill, and no new row in Meetings.
3. Press Record in Meetings. Expect the same.
4. Join a test call (FaceTime or a Meet page) so the offer shows, then press Record on it. Expect the same, and the offer gone and not offered again for that call.
5. With a calendar event that has a call link, press Join and Record. Expect the refusal, with System Settings in front and the call link not opened.
6. Turn VoiceiQ back on and press Option-M. Expect a normal recording with a moving mic meter.
7. Optional: `tccutil reset Microphone io.blue.voiceiq` and press Option-M. Expect the system prompt and a recording, not the refusal.

## Neon's review at fc17554d (84: one Medium, two Lows)

- **Medium: a refused offer stayed on the pill.** Closing the offer set the phase to idle but didn't call `onCallEnded`, so `MeetingHUDController` kept the offer. It could re-show the offer once a dictation finished, or leave it on screen while locked. Its Record then did nothing, and the pill stayed in use. The refusal now calls `onCallEnded`, as `detected(_:)` does when an offer ends.
- **Low: the pill showed on a locked screen.** `onMicrophoneOff` showed the pill before `reportMicrophoneOff`'s lock check. Now it returns early while the screen is locked, reports first, then shows the pill.
- **Low: the test only covered the idle path.** The test now checks that the meetings folder doesn't exist after a refusal, not just that the store lists nothing. A new test, `testADeniedMicClosesTheCallOffer`, raises an offer through `detected(_:)` (now internal so the test can call it), accepts it with the mic denied, and checks four things: the phase is idle, `onCallEnded` and `onMicrophoneOff` each fired once, and no folder was created.

## Neon's re-review at 0abd271e (86, one Medium)

The three earlier findings are closed. Neon opened `MeetingEngine.join` (`NextMeetingCard.swift`) and found the opposite of my first decision. With the mic denied, the refusal opened System Settings, then the call link opened over it, and the owner landed in a call nothing recorded. That's the silent failure this PR removes, so the decision is reversed: `startRecording` now returns false only for a microphone refusal, and `join` then returns without opening the link. A capture failure still opens it, as before. A phase check wouldn't do here: a refusal leaves an earlier `.failed` phase as it was. Once the microphone is on, Join and Record records and joins as usual.
