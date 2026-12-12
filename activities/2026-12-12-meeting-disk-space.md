# Mac meeting disk protection, 2026-12-12

PR #358 follows Transcripted's 100 MB warning and 50 MB stop thresholds.
Each recording owns one cancellable check loop. A late disk read cannot stop
a later meeting or block its first check. Both audio queues report the first
write failure to the main actor. Stop checks again after draining the queues
so a manual stop cannot mask the last write error.

A storage stop keeps the tracks for Retry. Starting transcription immediately
would write more files to the same volume. Mac model downloads count concurrent
requests together because each model has its own store. The largest recording
reserve applies once across the downloads. iPhone behavior is unchanged.

Regression checks use synthetic capacities and write errors. The signed app
uses the isolated [test folder](../docs/MEETINGS.md#low-disk-space-on-mac).
Reverting the PR needs no data migration. Older builds can retry these meetings.
