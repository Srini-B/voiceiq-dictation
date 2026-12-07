# iPhone test hosts no longer start CloudKit, 7 Dec 2026

Follow-up from the 7 Dec upstream watch (`2026-12-07-upstream-watch.md`). cyron asked for it the same day.

## Why

Unsigned iPhone `KeyboardTests` crashed their host app in `CKContainer.init`, called from `MeetingSync.enable()` (`MeetingSync.swift:106`). `HistorySync.hasContainerEntitlement` checks the iCloud container entitlement on the Mac, but on iOS it always returned true. An unsigned Simulator build has no entitlements, so CloudKit raised its missing-entitlement exception. The Mac mini worked around this by writing `DebugDisableCloudSync` into the simulator app's defaults before each run.

## Change

On the Simulator, `hasContainerEntitlement` now reads the app's entitlements the way the Simulator does: from the `__TEXT,__entitlements` section of the main executable. If the section is missing (an unsigned build), or doesn't list `iCloud.io.blue.voiceiq`, History and meeting sync stay local, as they do for ad-hoc Debug builds on the Mac. Devices are unchanged: they run only signed builds, which carry the container.

## Checks

On the Mac mini, on fresh simulators with `DebugDisableCloudSync` set nowhere:

- **origin/main `5670da38`:** KeyboardTests exited 65. The test runner crashed before connecting, with EXC_BREAKPOINT in `CKContainer.init(identifier:)` from `MeetingSync.enable()` (`MeetingSync.swift:106`), called from `AppModel.init`.
- **This branch at `842b8812`:** KeyboardTests passed 86/86 and exited 0. The log shows "no iCloud container entitlement" for both meeting sync and history sync.
- **The section, unsigned:** the test host's executable has no `__TEXT,__entitlements` section (checked with `otool` and `size -m`).
- **The section, ad-hoc signed** (Xcode's "Sign to Run Locally", no team): the section is there, 859 bytes, and lists `iCloud.io.blue.voiceiq` with CloudKit, so signed Simulator builds keep syncing. `codesign -d --entitlements` shows an empty dict for that build. On the Simulator the entitlements live only in this section, which is why the check reads it rather than the signature.

The Mac mini no longer needs the `DebugDisableCloudSync` workaround for KeyboardTests.

## Neon's review at 15a07583 (93, two Lows)

- The check assumed dyld's image 0 is the main executable. That's true in today's Simulators, but dyld doesn't promise it. The check now takes the first loaded image with a 64-bit `MH_EXECUTE` header, which is still image 0 in practice.
- The section size is converted with `Int(exactly:)`, and an empty section counts as no entitlements, rather than trapping or parsing empty data.
