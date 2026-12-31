# 2026-12-28: Calendar start alerts

Calendar access for notes does not imply permission to interrupt or capture
audio. Alerts are a separate Mac-only preference. The Mac uses the existing
calendar join path and a nonactivating panel for temporary banners. Mobile
calendar behavior stays unchanged. See [Meetings](../docs/MEETINGS.md).

The calendar offer and the detected-call pill share the HUD's existing offer
callbacks. A covered call uses non-quiet dismissal so a live source remains
available to Option-M until the detector clears it. No detector, capture,
auto-end or recording-stop changes.

Linux Swift 6.2 replayed the production selection and action policy against
synthetic occurrences with 25 assertions, including a cleared notification,
removed event, active recording, disabled banners, no link, unrelated service,
and one second before and exactly at event end. No calendar, recording or call
was opened. This is not an Apple build or a native delivery or focus check.

## 2026-12-29: PR #492 after the 0.30.0 hold

Neon pass 1 scored 76/100 on f64b84e9. The changes allow one second of
presentation skew without starting early, check live sources again at delivery,
consume each action before awaiting permission, refresh the permission warning,
handle missing displays and order simultaneous offers by occurrence ID. Usage:
127,290 input + 51,167 output = 178,457 tokens (48,043 thinking), 857,458 cache
reads. Weekly remaining 76% → 75%, five-hour 75% → 97% across reset.

Neon pass 2 scored 93/100 on 51fa03d7, closing all six findings. Usage:
66,142 input + 37,540 output = 103,682 tokens (35,324 thinking), 106,828 cache
reads. Weekly remaining 73% → 72%, five-hour 89% → 87%. Two new Low findings
led to a wake at the one-minute suppression boundary and handling early
deliveries consistently. An early click waits at most one second for the
start, then checks permissions, the event and recording state again.

On 51fa03d7 the Mac mini passed 34 calendar and call tests, both unsigned
builds and synthetic panel probes (focus, detection changes, shortcut routing,
dictation and recording guards). These did not exercise live notifications.
In signed Mac test mode, check
notification dismissal, cancellation, event end, the call-offer switch while
the panel is visible, Option-M after a covered call ends or detection stops,
and focus during dictation and recording in signed Mac test mode.
To disable, turn off meeting start alerts; the next refresh clears only
VoiceiQ meeting notifications.

## 2026-12-29: One titled panel before release

After #492 merged, cyron asked for the invite title and one notification.
Keep the persistent window and remove system delivery, including its permission
prompt. No release shipped the old scheduling path. The panel requires a running
Mac app and shows titles on screen, including during Focus. No titles enter
Notification Center. The auto-stop change will reuse the same window and its
ID-scoped dismissal so a stale calendar refresh cannot hide a stop question.

The synthetic policy check covers simultaneous starts, a renamed invite,
dismissal, recording, and a matching call followed by a different call on the
same service. Turn off **Notify me when meetings start** to disable start offers.

PR #499 Neon pass 1: 92/100, no High or Medium. 106,599 input + 66,966
output = 173,565 tokens (65,128 thinking), 528,630 cache reads. Weekly
remaining 69% → 68%, five-hour 76% → 71%. The four Lows covered opt-in timing,
immediate dismissal on call detection, shadow redraw and deadline tests.
The Mac probe confirmed both title lengths, focus, rename and scoped dismissal.
It could not press Dismiss via Accessibility. Synthetic action replay covered
dismissal and duplicate clicks. The second-call regression failed before the
recording-state fix and passed afterwards.

Neon pass 2: 94/100, all four closed, no High or Medium. 45,277 input +
19,311 output = 64,588 tokens (18,355 thinking), 77,232 cache reads. Weekly
remaining 68% → 68%, five-hour 71% → 70%. Redraw and invalidate the shadow
after every replacement, including a change between two differently sized
invites (one new Low).

## 2026-12-30: Keep the invite after joining elsewhere

The 0.31.0 review found that joining Zoom outside VoiceiQ suppressed both
the pill and the unanswered invite. Keep the invite pending while the
matching call is detected, but spend its pill suppression once. Record uses
the detected source and the selected calendar event without opening the URL.
A dismissed invite stays dismissed.

The synthetic policy replay returned no panel on main and the same invite
with Record after the fix. Action replay checked the detection change before
redraw, source loss, duplicate clicks, access loss and event replacement.
No real meetings or calls were used. Turn off meeting start alerts to revert
to call offers alone.

PR #500 pass 1: 82/100. Neon found a browser-to-app handoff could restore
the pill (Medium), and loss of detection before redraw could reopen the URL
(Low). Store the source when covering the call and transfer it on a matching
handoff. Both synthetic replays failed before this change and passed after.
94,510 input + 40,915 output = 135,425 tokens (38,568 thinking), 307,313 cache
reads. Weekly remaining 66% → 65%, five-hour 91% → 88%.

## 2026-12-31: Restore call offers after a failed start

The 0.31.0 review found that a failed recording start blocked the next
call callback. Without that callback, the calendar refresh removed an
unanswered invite when the user joined elsewhere. Let a new call replace
the failed phase just as it replaces idle. Quiet calls and active recordings
still suppress offers. The regression uses a file in place of the meetings
directory to force a storage failure before opening an audio device.

On the Mac mini, the test alone saw no Zoom offer and the phase stayed
failed. With the fix, all 39 call, calendar and microphone tests passed,
as did both unsigned builds and the plist check. Neon passed at 98/100
with no open findings. No live calls or calendar data were used.
