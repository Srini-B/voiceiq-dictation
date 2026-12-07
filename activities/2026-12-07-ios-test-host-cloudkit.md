# iPhone test hosts no longer start CloudKit, 7 Dec 2026

Follow-up from the 7 Dec upstream watch (`2026-12-07-upstream-watch.md`). cyron asked for it the same day.

## Why

Unsigned iPhone `KeyboardTests` crashed their host app in `CKContainer.init`, called from `MeetingSync.enable()` (`MeetingSync.swift:106`). `HistorySync.hasContainerEntitlement` checks the iCloud container entitlement on the Mac, but on iOS it always returned true. An unsigned Simulator build has no entitlements, so CloudKit raised its missing-entitlement exception. The Mac mini worked around this by writing `DebugDisableCloudSync` into the simulator app's defaults before each run.

## Change

On the Simulator, `hasContainerEntitlement` now reads the app's entitlements the way the Simulator does: from the `__TEXT,__entitlements` section of the main executable. If the section is missing (an unsigned build), or doesn't list `iCloud.io.blue.voiceiq`, History and meeting sync stay local, as they do for ad-hoc Debug builds on the Mac. Devices are unchanged: they run only signed builds, which carry the container.

## Checks

See the PR for the Mac mini run: KeyboardTests without the `DebugDisableCloudSync` workaround, and the section check on the unsigned test host.
