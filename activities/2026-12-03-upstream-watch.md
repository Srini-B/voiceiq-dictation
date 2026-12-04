# Upstream watch, 3 Dec 2026

Reviewed Hex `9ab706cd..5a9d956c` (80 commits) and Blurt `d850716a..91f58ea4` (19 commits). FluidVoice has no new commits since `69dd1b14`. The baselines are updated in `docs/upstream-watch.md`. The closed-source changelogs were not re-read this run.

## Built (one PR each, gated by a Gemini 4 Neon review through agy, the Mac mini and CI)

- **#258: Hex keyboard sync, `aba95a8f` to `5a9d956c`** (merge `fbd61c1d`). Brings in previous-word repair, per-thumb Adaptive touch, faster and more accurate swipe, journal saves on memory warning, and the trackpad latch pop (Hex's Labs boundary ticks stay off). Patches 0001–0014 still apply, and a new 0015 excludes only `adaptive-touch-v2.bin` from backup, not the App Group root. `en.valid` and `en.hxkg` are left out of the manifest. Neon 96. KeyboardTests passed on the Mac mini, 48/48. Details in `2026-12-03-hex-keyboard-sync.md`.
- **#261: saved-data fixtures** (merge `f724bbc0`). Frozen samples of what v0.1.0 to v0.9.0 saved (dictations, meetings, a synced meeting, the Dictionary, the trigger and shortcuts), read through today's stores. Idea from Blurt `acde83c` (MIT); no code taken. The test caught #254's change of Dictionary `misspelling` and `learnedFrom` to lists while the PR was open, and was updated to expect lists from the same v0.5.4 data. Neon 95. On the Mac mini, at `3af7ff2f` (cut from `7d6aaebc`, before #254 and #257), the SavedData tests passed 10/10 and the full VoiceIQCore suite ran 458 tests: 457 passed, 1 skipped (a keyboard-layout test the Mac mini's ABC-India layout can't run), 0 failed. No Mac mini run was made on the merged tree; CI's VoiceIQCore tests job passed on the merged head `a179d0ce`. Details in `2026-12-03-saved-data-fixtures.md`.

## Routed

- **"Who spoke when in meetings":** Hex `bac83123e` (missing call apps and pages, and Meet titles with an en dash; since built as #259), `d4be622b1`, `c7bf4b038`, `bf77ce946`, `e162f0501`, `be0fe9fc6`, and the speaker commits `ed92852c8`, `218257717`, `b54854cd5`, `6e8432df0`, `487c09cc2` and `0063f5fa4`.
- **Writer and Dictionary owner:** Hex `940342cbc` and `104a9f117` (stray capitals when Tidy falls back).
- **AssemblyAI owner:** Blurt `d9f1d18` (`rewrite_mode` fast), for information only.
- **Voice isolation:** Hex `1374f33ea`, the remaining part: whether an idle `prepare()` on a Bluetooth input switches it to HFP. Not verified.

## Skipped

- **Already in VoiceiQ:** Hex `1374f33ea` (main part), `4ff423824`, `6e237bea1`, `5b3f7abf5` and `8bdcb94c6`; Blurt `4a0d05f`, `e95f9c6` and `c0c0167`.
- **Not applicable:** Hex's Windows, Linux, Android, site, CLI, Cleanup v2, screenshot and annotate, and Labs commits.
- **Low value for now:** Blurt `aa5bedf` (seeded property tests).

## Follow-ups (not done)

- #261: add a `.modifier(HotkeyKey)` trigger fixture (Neon Low).
- #258, to report to Hex with no patch: `TypingJournal.enqueueSave` doesn't recheck `erasedAt` on the write queue; `TypingJournal.writeSnapshot` sets no file protection or backup exclusion; and the `!isHostLagging` check in `commitRetroactiveRevision` is dead.
- #258: English swipe without `en.hxkg` differs from Hex's tuned decoder and is unmeasured on a device.
- #258: every user's Adaptive touch profile restarts once, because the v1 file is deleted on first load. Worth a line in the release notes that carry it.

## Notes

- #261: Neon's other Low is rejected, and `2026-12-03-saved-data-fixtures.md` stays unchanged. Neon said that note's "There is no v0.1.0 tag" is wrong, but the note is right: origin has no `v0.1.x` tag or release. The `v0.1.0` tag Neon saw at `d9512218` comes from the upstream Jot repo (google-gemini/jot-gemini-transcribe-macOS), not from a VoiceiQ release.
- The Mac mini test counts above come from the Mac mini runner's reports in the watch thread; they are not recorded in git or in PR comments.
