# 2026-11-29 — iPhone Meetings: an explicit swipe Delete

**Why.** A Fable review read the iPhone Meetings row's custom leading swipe
(Folders) as taking away the swipe-left Delete that `ForEach.onDelete`
synthesizes, as Apple documents for `swipeActions`. In the iOS 27.0 Simulator
it did not: main still offered a red Delete. A real device and older iOS
versions (the deployment target is 18.0) were not tried.

**What.** PR #189. The row has its own trailing destructive Delete swipe,
red, hidden while the meeting is busy, instead of `onDelete` and
`deleteDisabled`. On iPad, deleting the note open in the detail column now
closes it (the page reloads on a local delete), and its card says "This note
was deleted." PR #193 then makes this swipe ask first.

**Verification.** iOS 27.0 Simulator, iPhone 18 Pro and iPad Pro 11-inch,
seeded meetings in the Simulator only, swipes driven with AXe. Swipe and full
swipe delete from list and disk, Folders still opens its sheet, a recording
row offers no Delete, and the iPad detail returns to "No note selected". Fable
5.2 review 93/100. CI green.
