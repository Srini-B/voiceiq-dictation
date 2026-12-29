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

After the stale-offer rebase, check
notification dismissal, cancellation, event end, the call-offer switch while
the panel is visible, Option-M after a covered call ends or detection stops,
and focus during dictation and recording in signed Mac test mode.
To disable, turn off meeting start alerts; the next refresh clears only
VoiceiQ meeting notifications.
