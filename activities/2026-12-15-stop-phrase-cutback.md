# Stop phrase cut-back

On 2026-12-15, after #417 used both Neon passes, the release owner cut it back to its reviewed matcher without word segmentation.

#417 went through these rounds:
- Neon pass 1 on bd3129c3 scored 74. It found four Mediums: false stops on joined realtime turns, tokenization and punctuation, the command-only History upsert, and the order of Smart retry.
- Codex then raised a P2 on 93d42f24: Chinese and Japanese text without spaces is one token, so 发送报告停止。 never matched 停止. Pass 2 was held before it started, so the pass cap was untouched.
- 55c69797 added Foundation `.byWords` segmentation for that text. It passed the Mac checks: 13/13 focused tests, 763 Core tests with one layout skip, both unsigned builds, and the red/green controls.
- Neon pass 2 on 55c69797 scored 86. Every earlier finding and CodeRabbit's three Minors were closed, and Neon found no regressions against main. The remaining Medium and Low were both in the new segmentation code: punctuation anywhere in the turn turned segmentation off (发送v2.0停止。), and only the right-hand boundary was checked (发送报告stop).

## Decision

The cut-back is 55c69797 with the segmentation path removed. Matching uses only the separator tokens that pass 2 reviewed. The fresh-turn rule, the command-only cancel with its discard marker, Smart retry stripping before Dictionary rules, and the shared settings key all stay.

The older fallback, exact phrase as its own utterance only, was rejected. It would drop trailing-phrase matching ("send the report, stop") and rewrite matching that had already passed review.

## Known limitation

In Chinese and Japanese, the stop phrase matches only as its own token: spoken alone as a final turn (停止。), or after a space or punctuation (发送报告，停止。). 发送报告停止。 does not stop the recording. An issue tracks segmentation, with Neon's two cases as tests, and the release notes state the limitation.

The cut-back gets one Neon gate after the Mac checks on its frozen head.
