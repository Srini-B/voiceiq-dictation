# Draft feedback during the 0.15.0 check

On 12 December, one of three synthetic TextEdit runs on `f5df17ed` left the initial draft in the field. History had the corrected name. The test read the field again after the History save. The retained logs show the writer's balance warning, but no record of which draft check failed. The test did not preserve the row's `keptDraft` value.

The foreground pill gave the writer warning priority over a known draft left in the field. The warning could hide a failed replacement or a lost draft. An unseen paste already took priority. The coordinator now reports the draft result first and logs the branch and reason without the transcript. It never tries a second paste, which could duplicate text or overwrite an edit.

The same check missed a VoiceOver announcement. The pill released queued speech when the session entered finalization or cancellation, before the audio engine finished stopping. The Mac now waits for all captures to stop, including a cancelled one that overlaps the next start.

## Signed Mac check

On `f01aa98f`, the [Mac mini run](https://github.com/Srini-B/voiceiq-dictation/pull/371#issuecomment-7648189484) showed the edited draft reason during the second recording and again in a separate foreground test with no writer balance. Both History rows matched. The HUD queued the message at 13:49:11.650 IST and posted it after capture stopped at 13:49:17.979. VoiceOver captions showed the full reason. Captions verify delivery, not uninterrupted speech. A separate AppKit control missed its first announcement even with a 400 ms delay, so the app does not add a fixed delay.

All three unedited repeats showed the draft and then "Ask Hanna to join." in TextEdit. History matched and `keptDraft` was empty. The original miss did not recur. The [targeted checks](https://github.com/Srini-B/voiceiq-dictation/pull/371#issuecomment-7647960458) caught both masked notices and all four capture lifecycle failures in the negative controls. The release script ran 670 tests with one skip and no failures. The test restored build 100 and the original settings. Nothing was published.
