# Dec 28: Stop must precede the field lookup

The 0.30.0 release review found that two different fields could share one Accessibility container. On the Mac mini, synthetic focus responses on the held revision let the system lookup pin even a window or application. Both lookup paths accepted a group, web area or scroll area. When neither read showed text, the matching container could authorize a paste. Both paths now require the same identified text control. If only a container is available, keep the preview, clipboard and History, and wait for an explicit paste.

**Measured on the held code and [#485](https://github.com/Srini-B/voiceiq-dictation/pull/485#issuecomment-8153170592).** The probe delayed the first Accessibility read while feeding 16 kHz synthetic audio through the real capture queue. At delays of 100, 500 and 1,500 ms the stream included 100, 500 and 1,500 ms after Stop. The CAF read back 100, 500 and 1,415 ms respectively. The coordinator had queued the stop on the same actor that was blocked reading the field. With the synchronous cutoff and independent drain, both outputs had zero post-Stop samples at all three delays. They matched exactly, including all 80 late frames out of the expected 8,080 before Stop. The longest call still blocked for 2,247 ms. The test measured from the coordinator's Stop intent, not from a physical key press. It used no real audio.

**Source inspection only on v0.29.1 (124).** `DictationController` looked up the field asynchronously at recording start. `DictationCoordinator.finalizeSession` queued Stop without a synchronous field read. [#482](https://github.com/Srini-B/voiceiq-dictation/pull/482) added that read on the held branch. The older recorder did already set the drain target inside `stop()` and pass whole buffers to both outputs. The risk from other delays therefore predates #482. The measurements above do not describe the shipped version.

**Retry and meeting handoff.** On [the second review head](https://github.com/Srini-B/voiceiq-dictation/pull/485#issuecomment-8153987469), a deliberately reused recorder started before its previous stop finished after a failed start, a cancellation and Esc during finalization. A cutoff during a watchdog rebuild produced one false restart notice and a late start reset 701 frames to zero. The app factories normally provide fresh recorders. The coordinator now tracks every drain, waits before reusing the same recorder and discards callbacks from older sessions. A fresh recorder can still start while another drains, unless its hardware start is in progress.

The [meeting check](https://github.com/Srini-B/voiceiq-dictation/pull/485#pullrequestreview-6531937450) also reproduced: with dictation exclusion enabled, the saved meeting mic track kept none of 560 post-Stop samples while the main actor was blocked. The mic now masks the dictation interval by input time, before conversion and again on output. This keeps the private samples out of the converter's history without extending silence through the field lookup. Manual mute still wins. Untimed input keeps the conservative drain rule.

The [rerun](https://github.com/Srini-B/voiceiq-dictation/pull/485#issuecomment-8154440600) kept all 560 later samples and silenced all 240 private ones. [Neon](https://github.com/Srini-B/voiceiq-dictation/pull/485#issuecomment-8154675637) closed the retry and handoff findings. Two smaller cases reproduced on the Mac mini: Stop during a device change left a gap at 125 ms even though the new mic never started, and an empty muted buffer started the meeting clock and entered the copy path. Record the gap only on a successful switch and skip empty buffers before starting the clock or copying samples.

## A previous insert could delay the next Stop

The second release review found a delay before the coordinator received the intent. On the Mac mini a previous detached insertion held the main actor in a simulated Accessibility read. A background thread sent the next key-down through `EventTapEngine.handle` without posting a system event. [#487](https://github.com/Srini-B/voiceiq-dictation/pull/487) closes both tracks on the tap thread before enqueueing the UI work. The switch to the neutral clipboard notice also distinguished an unidentified field from a proven focus change. Neither path posted a paste or Return.

| 16 kHz synthetic markers during a 1.5 s stall | Before | With tap cutoff |
| --- | ---: | ---: |
| Pre-Stop samples in each dictation output | 8,000 | 8,000 |
| Later samples on the stream | 24,000 | 0 |
| Later samples read from the CAF | 22,720 | 0 |
| Private samples heard in the meeting | 0 | 0 |
| Later samples the meeting kept | 0 | 24,000 |

The results matched for a second key-down, a key press during a pill-started recording and an unlocked `.finalize` sent to the tap callback. Mac has no key-up recording mode. This probe didn't drive an iPhone, a physical mic or a real editor. Untimed input still depends on callback arrival and the recording cannot guarantee recovery of audio delayed beyond the 160 ms drain wait.

The [refused-start regression](https://github.com/Srini-B/voiceiq-dictation/pull/487#discussion_r5078916680) also reproduced: a press during finalization left its ID behind. The next ⌘Esc missed the recording and the fake inserter received text. A refusal now retires only the matching pending ID. A queued or denied start leaves the earlier job in the foreground.

[Neon’s first pass](https://github.com/Srini-B/voiceiq-dictation/pull/487#issuecomment-8165382174) found the same cancel could still miss if both presses arrived before the consumer ran. The Mac mini also reproduced two stale notices: an old start showed a password warning and an idle Escape erased one. The tap now tracks when the recording can accept an overlapping start. Only a current start can reset the shortcut or report a refusal, even if another press arrived during the password check.

**Focus during the delay.** With synthetic fields on both v0.29.1 and the first review head, moving to field 2 in the same app during a 500 ms stall sent a simulated paste and Return to field 2. Switching apps sent neither and copied once. The Stop key now requests focus off the main actor, and the coordinator waits for that one answer. A late or interrupted lookup leaves the text for manual recovery. Moving within the app before Stop remains intentional. The probe counts the paste, Return and clipboard decisions without touching another app.
