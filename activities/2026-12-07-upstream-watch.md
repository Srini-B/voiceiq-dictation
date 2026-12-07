# Upstream watch, 7 Dec 2026

This run reviewed:
- Hex `5a9d956c..7b1d4281`: 94 commits.
- Blurt `91f58ea4..ff3e9d4`: 30 commits.
- FluidVoice `69dd1b14..ae8a2542`: 5 commits.
- The Superwhisper, Wispr Flow and Aqua Voice changelogs since 28 Nov.

The baselines are updated in `docs/upstream-watch.md`.

cyron asked for this run on 7 Dec. It was gated by a Gemini 4 Neon review through agy (90 or more, with no open High or Medium), CI, and the Mac mini.

## Built

- **#299: Hex keyboard sync, `5a9d956c` to `7b1d4281`** (merge `bd90f7c0`).
  - It brings in the 15 iPhone keyboard commits.
  - Patches 0001–0019 still apply. Two new patches fix bugs found in review:
    - 0020: a quoted word is corrected inside its quotes and reverted with its closing quote.
    - 0021: deleting a selection leaves no stale host shadow, and doesn't touch learning or the typing log.
  - Neon 96. KeyboardTests 86/86 on the Mac mini at the merged head `ab4f4878`.
  - Details in `2026-12-07-hex-keyboard-sync.md`.
- **#301: Google Meet web apps count as calls** (merge `d5910c91`).
  - Idea from Hex `43d797cbb` (MIT), credited in `THIRD_PARTY_NOTICES.md`.
  - Details in `2026-12-07-meet-web-app-calls.md`.
- **#302: the clipboard is restored only after the app reads the paste** (merge `8888b6e0`).
  - Adapted from Hex `b494462ca` (MIT), credited.
  - Neon 96. On the Mac mini: 10/10 paste tests, and the full suite at 560 passed, 0 failed.
  - Details in `2026-12-07-paste-restore-after-read.md`.
- **#300: refuse the press when the microphone is denied.**
  - Idea from Blurt `43f6b51` (MIT), idea only, credited.
  - Merge `afd7c17e`. A bare-modifier press waits out the chord check before refusing, so ⌥-letter shortcuts stay silent. ⌘Esc and a live stop still reach the dictation.
  - Neon went 92, then 82 (two Mediums: a refusal left armed over a new or hands-free session), then 95. The last Low, a press during a warming session, was fixed as Neon suggested.
  - Mac mini: `MicrophoneAccessTests` 2/2 and an unsigned app build at `bf027006`. CI passed at the merged head `e0ac718f`.
  - Details in `2026-12-07-mic-denied-at-press.md`.

## Routed

- **Writer:**
  - Hex `e49c9d8f7`: "without" is never dropped as filler, and on-screen words don't join prose into compounds.
  - Hex `bd016b6ed`: "quote … end quote", limited to 12 words.
  - Superwhisper 3.5.0 Light/Standard/Heavy polish, and the 3.5.2 summary format.
- **AssemblyAI and non-live STT:**
  - Blurt `cb89d5d`, `be47b60`, and the key part of `38f455d`: remember a refused key and refuse the next press before recording.
  - Superwhisper 3.5.1: keep the realtime connection open.
- **Speaker names:** Meet web-app calls get no on-screen speaker names (follows #301). Context only: FluidVoice `2d7052a4`, Superwhisper's speaker avatars, and Chrupio (GPL-3.0, behaviour only).
- **Voice isolation and Bluetooth:**
  - Hex `62e6d594b`, `5c413a7a5`, `be2869cf3` and `19b80e2e5`.
  - The echo-lag note in `e49c9d8f7`.
  - Superwhisper 3.5.2's AirPods and music behaviour.
  - Earshot (MIT): a watchdog for a silent audio tap.
- **Meeting import:** Hex `37959a415`, coordinated file reads (`NSFileCoordinator`) for the Granola import.
- **Mac History:** Superwhisper 3.5.0 and 3.5.1's History ideas. Hex `1744bbca5`: measure first, and act only if p99 is above about 10 ms.
- **Keyboard "Add to Dictionary":**
  - Blurt `f28c331`, `15f4547` and `5561ed6`.
  - Wispr 2.0.5: text-replacement expansion and start/stop sounds.
  - Superwhisper iOS 3.7 and Aqua iOS 1.1.17: recording inside the keyboard, and hold-space to dictate.

## Skipped

- **Already in VoiceiQ:**
  - Hex `5025c6806`, `a4f2b09c5`, `9fe32e0dd` and `d350aefc4`.
  - Blurt `2a25efe`, `82d3bf3`, `899f434`, `0613376`, `e5df064` and `438c166`.
  - FluidVoice `2d7052a4` and `5dfca2a2`.
  - Close equivalents: Hex `9e47c2b73` (VoiceiQ cancels its auto-stop watcher inside `stopRecording`), Hex `ed2191443` (VoiceiQ stops at key-up by design), and Blurt `856644c` (`voiceiq://start-hands-free` and `voiceiq://stop`).
- **Not applicable:**
  - Hex's local streaming engine and local cleanup model, Labs, screenshots and Annotate, the control API, Windows, Linux, Android, the site, the Rust typing core, and CI and release commits.
  - Blurt's text-to-speech, selection-to-speech, AssemblyAI sign-in, and CI and release commits. Blurt `ff3e9d4`: VoiceiQ doesn't store terms comma-separated.
  - FluidVoice `3e6bed7f` (FluidServe arguments) and `8bfd21b1` (PostHog).
  - Superwhisper Windows and Android.
- **Not checked:** FluidVoice `ae8a2542`, a crash on early macOS 27.2 betas. VoiceiQ uses the same date comparisons, but nobody checked whether they crash there.
- **Not routed:** Granello (MIT, vocabulary hints), and Wispr's iPhone Notetaker widgets (3 Dec) and summary-language regeneration (27 Nov). Look again next run.

## Follow-ups (not done)

- Run `scripts/keyboard-memory/check.sh` on the Mac mini, in a release-class slot, before the next release that carries #299 and the keyboard "Add to Dictionary" PR.
- `docs/IOS.md` needs the #299 keyboard text after the keyboard thread's PR lands. The text is in `2026-12-07-hex-keyboard-sync.md`.
- To report to Hex, with no patch:
  - The quoted-word token range (our 0020).
  - The selection-delete shadow (our 0021).
  - Two Swift 6 warnings at `FullKeyboardView.swift:836-837`.
  - Unwrapped inserts in `DeleteWordSwipe`, `FullKeyboardView`, `+FullAccess`, `+Hangul` and `+Selection`.
- Unsigned iPhone `KeyboardTests` crash their host app in `CKContainer.init`, called from `MeetingSync.enable()` (`MeetingSync.swift:106`). On iOS, `HistorySync.hasContainerEntitlement` always returns true. The workaround: write `DebugDisableCloudSync` into the simulator's app defaults before the run.
- The iPhone Dictionary CSV import has the same uncoordinated read as Hex `37959a415`.
- Check how microphone permission behaves when a meeting starts with the mic denied, now that #300 refuses dictation presses.
- The 3 Dec release-note line about Adaptive touch restarting once is stale. Check it before the next release notes.
