# 2026-11-29 — Settings sync through iCloud

cyron asked whether the settings, including which options are on or off, could
be the same in both apps and come back after a reinstall. The AssemblyAI key
already synced through iCloud Keychain (#186), and the Dictionary and writing
rules already synced through iCloud key-value storage.

`SettingsSync` adds a third key-value value, `settings.v1`. Each setting in it
has its value and the time it changed, and the later change wins per setting
(docs/IOS.md › Settings sync).

Decisions:
- Key-value storage, not CloudKit: the values are small, the store is already
  shared by both apps, and it needs no schema.
- Preferences that only one app has (Mac pill and sound options, the iPhone
  keyboard's switches) sync too. The other app never applies them, and syncing
  them is what brings iPhone options back after a reinstall. Anything tied to
  the device stays on it: hardware, hotkeys, permissions, the Markdown folder,
  agent access, onboarding and consent. AssemblyAI consent stays per device on
  purpose (#184/#186).
- Changes are found by comparing the stored values with a record of the last
  reconcile, so no setter has to call the sync. Onboarding writes nothing for
  settings it leaves at their defaults, so a reinstall's defaults never beat a
  restored value.
- Migration: settings stored before this build count as the oldest change, and
  when both devices have one, each keeps its own. An update changes nothing the
  user set, and the next edit syncs.
- Test mode (`DebugDisableCloudSync` or `DebugDataFolder`) never starts it.

Verification: VoiceIQCore unit tests, which play out two devices and one iCloud
value (concurrent edits, reset to default, reinstall before and after iCloud's
first download, migration, per-device keys, and test mode), plus CI's Mac and
iOS builds.
