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

In Chinese and Japanese, the stop phrase matches only as its own token: spoken alone as a final turn (停止。), or after a space or punctuation (发送报告，停止。). 发送报告停止。 does not stop the recording. #419 tracks segmentation, with Neon's cases as tests. The release notes state the limitation when the stop phrase ships.

## Outcome

The cut-back (4c15f324) passed the Mac checks: 13/13 focused tests, 763 Core tests with one layout skip, both unsigned builds, and hosted CI. Its single Neon gate scored 86. Neon confirmed the segmentation removal was clean and found no conflict with #418. Two findings predate the cut-back:
- Medium: a curly apostrophe in the setting ("that’s all") doesn't match a straight one in the transcript ("that's all"), and the reverse.
- Low: 发送报告，"停止" leaves the comma and the opening quote, because the stripping and matching code use different separator sets.

0.19.0 ships without the stop phrase. #417 is closed with its branch kept at 4c15f324. #419, #416 and #413 are closed as deferred, so the release has no open items. After 0.19.0, the Hex Labs thread opens a new stop-phrase PR from 4c15f324 that normalizes apostrophes and quotes on both sides and shares one separator set. That PR gets a fresh review budget. The order after it is speakers-only mute, Fix typed text with web fields (#416), then the fuller Neutral voice (#413).

## #420 and its follow-up

#420 (e55d30db, the cut-back rebased onto 2c22ad74 with both findings fixed) scored 94 on Neon pass 1 and merged as ac6f7632. Neon raised two new Lows, both cosmetic quote trimming, tracked in #421:
- `She said "yes," finish now.` loses the closing quote and comma.
- 发送报告。"停止" leaves the opening quote after 。, ！ or ？.

#422 fixed both, and a Codex finding on its first head was fixed before review. Its single Neon gate on c5893f2b scored 84 with a new Medium: 她说"好。"停止。 loses the body's closing quote. That's worse than the Lows it fixed, so #422 is closed with its branch kept, and #421 is closed as deferred.

Decision: 0.20.0 ships the stop phrase as reviewed in #420, with the two Lows as known issues. No extra gate was granted for #422. After 0.20.0, a new PR from fix/stop-phrase-quote-boundaries gets a fresh two-pass budget and covers Neon's Medium and the related cases.
