# 2026-11-29 — Settings sync through iCloud

cyron asked whether the settings, including which options are on or off, could
be the same in both apps and come back after a reinstall. The AssemblyAI key
already synced through iCloud Keychain (#186), and the Dictionary and writing
rules already synced through iCloud key-value storage.

`SettingsSync` keeps each shared setting as its own key-value value,
`settings.v1.<key>`, with its value and the time it changed; the later change
wins per setting (docs/IOS.md › Settings sync).

Decisions:
- Where a dictation goes (dictation and cleanup source, on-device model and
  language, writing model) stays per device, although the brief listed the
  speech model choice as shared. The Fable 5.2 review at 60/100 showed a synced
  AssemblyAI choice blocks dictation on an iPhone without consent, and moves
  audio off the device on one with it. Tidy style and the dictation language
  are shared.
- One value per setting: a new install writing before iCloud's first download
  can only replace settings it changed since, so a reinstall never loses the
  rest, whatever iCloud does with that write.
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
- Migration: on an install that finished onboarding, every setting, unset ones
  as their default, counts as the oldest change, and each device keeps its
  own. An update changes nothing (a retention from the other device would have
  purged History), and the next edit syncs.
- Test mode (`DebugDisableCloudSync` or `DebugDataFolder`) never starts it.

Verification: VoiceIQCore unit tests, which play out two devices and one iCloud
value (concurrent edits, reset to default, reinstall before and after iCloud's
first download, migration, per-device keys, and test mode), plus CI's Mac and
iOS builds.

## Follow-up the same day (after #207)

The owner accepted keeping the speech route per device and asked for three
changes:
- Retention (how long audio and dictations are kept) is per device. A change
  on one device must never delete History or audio on another.
- A local change syncs once it has settled for a second, so the Mac sound
  volume slider makes one iCloud write per drag, not one per tick.
- The first-download check no longer counts a Dictionary value the same launch
  may have written itself. It counts a value iCloud sent that is readable
  here, or a VoiceiQ value in the store before this launch's syncs write. It is
  proved again on every launch, never stored (a backup restore brings the
  defaults back but not iCloud's store). Until then only this launch's edits go
  up, so a record restored from a backup waits too. Accepted gap: a value this
  install wrote in an earlier launch that ended before its download also counts
  as proof; iCloud key-value storage gives no signal for an empty download.
- Review rounds (Codex, Fable 5.2) added: a waiting change is stamped with the
  time it was last seen and that time survives a quit; a change back to the
  recorded value while settling still counts; quitting or backgrounding syncs
  a waiting change at once.
The note about keys added to the shared list later stays a code comment.
