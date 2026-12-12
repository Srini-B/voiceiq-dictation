# Draft feedback during the 0.15.0 check

On 12 December, one of three synthetic TextEdit runs on `f5df17ed` left the initial draft in the field. History had the corrected name. The test read the field again after the History save. The retained logs show the writer's balance warning, but no record of which draft check failed. The test did not preserve the row's `keptDraft` value.

The foreground pill gave the writer warning priority over a known draft left in the field. The warning could hide a failed replacement or a lost draft. An unseen paste already took priority. The coordinator now reports the draft result first and logs the branch and reason without the transcript. It never tries a second paste, which could duplicate text or overwrite an edit.

The same check missed a VoiceOver announcement. The pill released queued speech when the session entered finalization or cancellation, before the audio engine finished stopping. The Mac now waits for all captures to stop, including a cancelled one that overlaps the next start.
