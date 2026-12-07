# 2026-12-07: #240 settings and meeting sync follow-ups (PR #323)

Issue #240 listed seven findings from Neon's 0.9.0 pre-release review. Each was checked against main at c5b661d1.

| Item | Outcome |
|---|---|
| M1 remote value of another type lands in the ledger | Fixed: `SettingsSyncPlan.make(refused:)`; test |
| M2 `cloudSeen` survives an iCloud account change | Fixed: `SettingsSync.iCloudChanged` clears the proof and restarts `launchedAt`; test |
| M3 empty store never seeds | Not a bug: `DictionarySync` writes `dictionary.v1` on its first reconcile, so the next launch has the proof |
| M4 `measureDoneMeetings` generation checked once | Fixed: `MeetingSync.applyCopies` checks before each apply and at the end; test. The ignored `applyFromCloud` result is harmless: the repair's meta.json save enqueues the upload |
| L `zoneNotFound` | Fixed, treated like `unknownItem` |
| L keyboard `keepDraft` `inField` | Fixed, starts false |
| L `continuingSentence` ASCII spaces | Fixed, any whitespace; test cases |

## Verification

- Mac mini (lobsters-mac-mini), ba1a587 and 2b29c2a: `swift test --package-path VoiceIQCore` 598 passed, 0 failed, 1 existing skip; unsigned VoiceIQ and VoiceIQiOS builds succeeded.
- GitHub CI green on both heads (the first core-tests run at 2b29c2a was cancelled unstarted, with no runner; the rerun passed).
- No test touches iCloud. Account switching is covered by `iCloudChanged` and `SettingsSyncPlan` unit tests only.

## Neon

- ba1a587 (BASE c5b661d1): 82, one Medium (`applyCopies` did not re-check after the loop) and two Lows (account change reconciled before the new account showed; test mutated `SettingsSync.shared`). Usage total 173,913 tokens; weekly 59.27% → 58.35%, 5h 43.40% → 39.72%.
- 2b29c2a (BASE ba1a587): 97, all closed, nothing new. Usage total 52,452 tokens; weekly 55.25% → 54.96%, 5h 27.32% → 26.14%.
- Telemetry recorded off earlier the same day (08:59 and 09:22 IST).

## For cyron to try (needs two Apple IDs)

On one device with the release build, sign out of iCloud and into a second Apple ID that has VoiceiQ data. Settings changed before the switch should not appear in the second account until its values have shown on the device; then the next edit syncs.
