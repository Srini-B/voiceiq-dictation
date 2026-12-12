# 2026-12-12: Follow-up to the 0.14.0 release check

## English take-backs

The streamed draft and the final insertion used different marks before "not". The English tidy path preserved either mark. It now uses a comma when the speaker repeats the cut-off word after "not" and follows it with a comma. The punctuation alone doesn't tell us which words to delete. Quotes and **As spoken** keep the original text.

On the Mac mini, `TidyTests.testTakeBackAfterACutOffWord` failed three assertions on 83cca394. The Tuesday example kept the attached hyphen or em dash, and the Sam example kept the hyphen. Run `swift test --package-path VoiceIQCore --filter TidyTests.testTakeBackAfterACutOffWord` to repeat the check.

With the fix, all six targeted tests passed on the mini, including the existing test that switches speakers between tracks after a redo. [PR #356](https://github.com/Srini-B/voiceiq-dictation/pull/356) merged as 52494461 after the package tests and both app builds passed. Neon reached its weekly reserve. The release thread has a deferred review scheduled for 13 December.

## The transcript exposed every turn

The release check filtered the accessibility output by speaker name. On the published, signed and notarized build 101, the same filter kept all 16 headings and none of the spoken lines. Without the filter, all 16 saved lines appeared in order, including offscreen lines, before and after **Redo transcript and notes**. No app change was needed.

To repeat the check in [test mode](../docs/DEBUG_LOG.md#test-mode), read the transcript text area's full `AXValue`. Search for each saved segment's text starting after the previous match. Compare the value with `AXStringForRange` over the full `AXNumberOfCharacters` and with Select All and Copy. All three strings matched, with 1,487 UTF-16 units before the redo and 1,479 after it.

## Play followed the new speaker ID

Use two synthetic English tracks, each 128 seconds long, in 16 kHz mono float CAF format. Alternate eight-second slots between Daniel on system audio and Samantha on the mic at 165 words per minute. Before opening the meeting, give the remote speaker ID `s91` in the saved transcript. This forces a different ID on a real redo without relying on changes in speaker order.

Leave **Assign speakers** open during the redo. On build 101 the remote speaker changed from `s91` to `s1`. Both times, Play changed to Stop, `lsof` showed `system.caf` open, and the file closed when Play returned. The existing playback code passed. The test key lacked LLM Gateway balance, so notes failed after transcription. The mini returned to build 100 with the original settings, no test key and test mode off.
