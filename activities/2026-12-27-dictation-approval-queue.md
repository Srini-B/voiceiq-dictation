# Dictations waiting for approval, 2026-12-27

The signed build 123 check found that a hands-free dictation without approval became a failed credential rejection. The release was held. At bf6976d3 the Mac mini regression test failed for both providers, foreground and detached: no pending rows and no retries after approval. The rejection control passed.

The recording preflight now distinguishes missing permission from a provider rejecting a submitted key. Both kinds of dictation job persist an approval wait before notifying the queue, so a concurrent approval cannot miss the new row. The iPhone keyboard normally checks setup before starting; Notes already uses the meeting service wait. No old `auth` rows are reclassified because they could be real rejections. No change to the upgrade notice or the consent requirement. Reverting the fix leaves queued rows readable but would strand new pre-approval dictations again.
