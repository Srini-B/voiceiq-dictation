# Keyboard: Smart context autocorrect, Hex sync to 0866310d (2026-12-08)

## Why

cyron (8 Dec) asked for Hex's announced keyboard improvements in VoiceiQ:
sentence-level on-device autocorrect that catches real-word typos ("how can
we fix thus?", "My moms birthday") and fixes the word behind the cursor with
one-tap undo, adaptive touch, Shift key targets, word memory and symbols
above the number row. Later the same day: don't wait for Hex's next update.

## What was already public, and what this adds

Everything announced was already in Hex's public repo, as Labs code behind
switches: the typing model HexTypingLM-38M (release `ios-typing-lm-v1`, 6
Dec), `RetroactiveWordRepair` and its neural pass, Shift key targets
(`adaptiveTouchHitTest`), own-word learning (`LearnedWordsStore`) and the
number-row symbols (`204de0997`). Hex's `a70b93f1` turned Smart context and
Shift key targets on by default. Only the model download lives in Hex's
app, not the keyboard. So the work is:

- Sync the keyboard to `0866310d` (sentence-aware swipe `5d1fcbe2`, caps
  lock after an automatic capital `185b2ec9`, the defaults `a70b93f1`, a
  Labs clipboard panel `479761d8` that stays off). The 24 patches rebased
  with 3-way merges onto the new tree; none changed intent.
- The app downloads the model (`TypingModelDownload.swift`, adapted from
  Hex's `TypingLMDownload.swift`), and the keyboard loads it
  (`TypingBridge.loadTypingModel`).
- Learning always on: `0025-voiceiq-learning-always-on.patch`; `0004`
  (session-only keeps with the switch off) is deleted, and the Learn how I
  type switch leaves Settings. Adaptive touch was already always on (`0011`).

## Model licence

`LICENSES.md` inside the zip: trained from scratch on FineWeb, FineWeb-Edu,
FineWeb-2 (ODC-By 1.0), OpenAssistant oasst1/oasst2 and Aya (Apache-2.0); no
base or teacher model; Wikipedia, synthetic GPT data and NC/SA sources
explicitly rejected. `metadata.json`: "ODC-By-1.0 / Apache-2.0 clean-room".
The weights have no separate licence; they are a release of Hex's MIT repo.
ODC-By asks for attribution of the data, given in THIRD_PARTY_NOTICES.md.
Fine for VoiceiQ, which downloads it and does not redistribute it in the app.

## Size and memory

| What | Measured |
|---|---|
| Download | 69,548,524 bytes (pinned SHA-256 `0e305a02…a9a6`) |
| On the iPhone once installed | 76.3 MB (compiled model + tokenizer table) |
| Mac, Neural Engine probe (`typing-model.swift`) | footprint 31.7 MB loaded, 34.8 MB after 20 predictions, 1.5 ms per prediction |
| Keyboard memory gate (`check.sh`, model absent) | PASS: steady 40.0 MB (46), peak 51.5 MB (56), growth 0.0 (3) |
| Same with the model loaded on the simulator's CPU (`KBM_TYPING_LM=1`) | steady 41.2 MB, peak 50.3 MB, growth 0.0; load 0.80 s first, 0.34 s after |

The simulator sets no memory limit (available 0), so `TypingLMBudget`
allows the load there; on an iPhone it loads only with a 131 MB or higher
limit and 48 MB free, which keeps it off 4 GB iPhones (also gated by
`TypingLMHardwareGate`, 6 GB).

## Verification

Mac mini (2026-12-08, thread T-01a25355-27b1-7770-ab5f-d4446a089d4b):
VoiceIQiOS simulator and VoiceIQ Mac builds succeeded; KeyboardTests 106
passed, 0 failed, 0 skipped, including
`testSmartContextFixesRealWordTyposBehindTheCursor` with the real model
("thus" → "this", "moms" → "mom's", "but" → "bit" fixed; the same words left
where right; one Delete undoes). The app's own download installed the model
in the simulator. In the live keyboard (field zoo, axe): "how can we fix
thus before the release" became "this"; "my moms car " → "My mom’s car "
(3.4 s between spaces); "my moms birthday " → "My mom’s birthday " at 4.7 s
but unchanged at 7.7 s; "well see " → "We’ll see ". The word behind the
cursor is fixed only while the next word ends within 5 s of it
(`RetroactiveWordRepair.State.maxAgeSeconds`, Hex's value), so scripted
typing slower than a thumb misses it. Kept as Hex has it.

## Rollback

Revert the PR; the keyboard then loads nothing (no model code path runs
without the download), and an installed model stays on disk until the app
is deleted.

## Review

- Codex (PR #333): a stopped download could overlap the next run on the same
  `.partial` and staging folder. Fixed in `66d936db` (`draining`).
- Neon r1 at `1e734611`: 68. Six findings: High, `TypingLMArchiveWriter.run`
  could hang when cancelled before its continuation was stored; High, the
  same overlap Codex found; Medium, leaving Wi-Fi cancelled an install while
  it unpacked and compiled; Medium, a running keyboard kept a removed model;
  Medium, Download offline asked about cellular data; Low, "Needs an iPhone"
  on iPad. All fixed in `987427f0`. Mac mini: builds pass, KeyboardTests
  106/106, Remove then Download reached Ready again.
  Cost: 294,436 tokens (input 264,287, output 30,149); Gemini weekly 35% to 34%.
- Neon r2 at `987427f0` (BASE `1e734611`): 96, all six closed, no new
  findings. Cost: 85,438 tokens (input 67,854, output 17,584); Gemini weekly
  33% to 32%. Telemetry off, checked 2026-12-08 08:41 IST.
- CodeRabbit at `987427f0`: four Majors in our code, fixed in `8260b083`.
  The download request refuses cellular and hotspots without a yes to
  cellular. A network change no longer cancels a run. Download offline
  starts nothing. A removed model clears a load the keyboard set aside.
  Five Majors were in Hex's clipboard history panel, which is off and has no
  switch in VoiceiQ. CodeRabbit withdrew them for VoiceiQ.
- Neon r3 at `8260b083` (BASE `987427f0`): 82. Medium: a Download the user
  tapped failed on Low Data Mode Wi-Fi. Medium: a keyboard stayed stuck after
  Remove then Download on the same screen. Low: an offline Download
  overwrote state while a run was going. All fixed in `bcb1a8ab`. Mac mini:
  106/106, and a fresh keyboard after reinstall loads the model and fixes
  "thus". Cost: 112,196 tokens; Gemini weekly 31% to 31%.
- Neon r4 at `bcb1a8ab` (BASE `8260b083`): 94, all r3 findings closed. One
  Low: a load still running for the replaced copy could leave the keyboard
  set aside. Fixed with Neon's own suggested change (unload on `.loading`
  too when the install date changes), checked by CI's iOS build. No r5:
  the gate was met at 94, and the fix is the reviewer's own two-case
  change. Cost: 91,137 tokens; Gemini weekly 31% to 30%.
- Codex at `bcb1a8ab`: `SmartPunctuation.closesOpenDoubleQuote` (Hex
  `5d1fcbe2`) reads a closing quote after a space (`"hello "`) as opening.
  A word slid after a later opening quote then gets no space before it.
  Real and minor, and it is Hex's code, so it is not patched here. To report
  to Hex upstream.
- Neon quota fell between reviews while no review held the lock: something
  else on the account used agy.
