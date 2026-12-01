# 2026-11-29 — The AssemblyAI key syncs through iCloud Keychain

**Why.** cyron, for the public TestFlight and internal builds: a key entered
on the Mac or the iPhone should appear on the other, so nobody enters it twice.

**What.**

- `KeychainStore` saves the AssemblyAI key as a synchronizable item
  (`kSecAttrAccessibleAfterFirstUnlock`) in the access group
  `G8K3545FJ2.io.blue.voiceiq.keys`. The Mac app's Release entitlements and the
  iPhone app's entitlements both list it in `keychain-access-groups`; each
  app's default group is its own bundle ID, which iCloud Keychain would not
  share between them.
- Reads prefer the synced item, then this device's item, then (Mac dev builds)
  the login keychain. A save that the build's entitlements refuse (-34018)
  falls through to the next store, so dev and fork builds keep working,
  without sync.
- Removal deletes the synced item, which iCloud Keychain removes on every
  device.
- Migration (`followSyncedKey`, at launch on both apps, until it succeeds
  once: `keychainKeyMovedToICloud`): a key earlier builds kept on the device
  moves into iCloud Keychain, and the device copy is deleted only after the
  move. When iCloud Keychain already holds a different key, the synced key
  is kept and this device's key goes to the device-only account
  `assemblyai-api-key.before-sync`, so it can be recovered until the next
  save or removal, which deletes it. When two devices
  move at the same moment, iCloud Keychain keeps one of the two. Either way
  both devices converge on one key.
- A replaced key is updated in place (`SecItemUpdate`), so a failed add
  can't remove the key from every device. Remove asks for confirmation on
  both apps, because it removes the key everywhere.
- iCloud Keychain gives no change callback. The apps check every 15 seconds,
  on a background timer, only on builds that hold the group
  and, on a change, post `.gtSettingDidChange("apiKey")` (and `apiKeySaved`
  for a new key), the notifications a save on this device posts. The Mac
  Settings badge, the Mac onboarding key step, the iPhone key card and
  `SetupMonitor` (iPhone onboarding) refresh on it.
- iCloud Keychain off: the item stays on the device and syncs once it is on.
  There is no API to ask whether it is on, so the copy says "With iCloud
  Keychain on".
- Never synced: the coding agent access key (it opens this Mac's local API),
  every key in test mode (`DebugDataFolder`, service
  `io.blue.voiceiq.test:<path>`), and the AssemblyAI key while
  `DebugDisableCloudSync` is set (service `io.blue.voiceiq.sync-off`, so it is
  never migrated later; the agent access key keeps its service).
  In those cases the app does not read, save or delete the synced item
  at all (`KeychainStore.stores(for:)`, tested in `CloudSyncSwitchTests`).

- Each app lists its own keychain group first and the shared group second,
  so items that don't sync keep the app's own group as their default.
  `release.sh` and `release-ios.sh` stop if the signed app lacks the shared
  group. A test checks both entitlements files against `KeychainStore`.

- With #184's consent gate: consent on the iPhone is a this-device-only
  Keychain marker (`assemblyai-consent`), not a UserDefaults date, because
  an iCloud backup restored to another phone carries defaults and that phone
  would then use a synced key without the sheet. No build with the default
  shipped, so it isn't migrated. `keepConsentForDeviceOnlyKey` runs before
  the move to iCloud Keychain, so existing iPhone keys keep working. The poll
  follows the stored key whatever the consent, so a key from the Mac shows as
  "Not in use" until the user agrees; a key removed on another device also
  withdraws this device's consent. The DEBUG unconsented-key seed is
  Simulator only, since on a device it would sync.

**Rollback.** Builds without the group read only the device item, which the
migration removed, so after a rollback the key must be entered again.

**Verification.** See PR #186.
