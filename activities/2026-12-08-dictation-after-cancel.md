# Slow dictation after ⌘Esc (2026-12-08)

In the 0.12.0 final Mac delta check (build e112b9d6), both dictations right after a ⌘Esc cancel took 4.3–5.0 s to the transcript, against 2.4–3.1 s in the 10-dictation set. The release thread asked us to reproduce it, find the cause, and fix it if it was ours.

## The cancel isn't the cause

- **Those two dictations, from their logs:** the client did everything on time. The upload finished at +0.37 s and the job was created at +0.67 and +0.79 s. The polls took 0.26–0.36 s each, with the usual gaps. Only AssemblyAI's time to finish the job grew: 3.9 s and 3.1 s from creation, against 1.6–2.4 s. Both jobs are the same clip and gave the same correct text (transcripts 428067c3-…, 9ebb308f-…).
- **The cancel itself:** in both cases it came while recording. Only the realtime stream and the streamed upload were in flight; no job existed yet.
- **Reproduction on the published notarized 0.12.0 (98), Mac mini, test mode, real 30-entry Dictionary:** 8 rounds of cancel-then-dictate, alternated with 8 plain dictations of the same clip. Job create → completed, p50 / p90:

  | Arm | p50 | p90 |
  |---|---|---|
  | After a cancel | 2190 ms | 2603 ms |
  | Plain | 2166 ms | 2483 ms |

  No job after a cancel came close to 3.9 s. A slow job also showed up with no cancel at all: run A's 5th dictation took 3971 ms and 7 polls.
- **From the orb**, replaying the app's sequence (realtime and streamed upload dropped mid-recording, the next dictation 0.5 s later), 12 pairs: p50 1.99 s after a cancel, 1.84 s plain. AssemblyAI's job time has a tail of 3–5 s with or without a cancel.

Conclusion: the 4.3–5.0 s dictations were AssemblyAI's job-time tail, which a cancel doesn't cause.

## What the run found instead: stalled streamed uploads

In 2 of the 26 dictations (one in each arm), the streamed upload answered only 6.5 s and 10.0 s after key-up, against 0.35–0.44 s in the other 24. The realtime stream timed out at the same moment ("no Termination within 4.0s"). The next call on the dictation's warm connection, the job create, then took a normal 0.42–0.45 s. So the network to AssemblyAI was working; the connections that had data in flight stalled. The cause is a hypothesis: packet loss near key-up, and TCP backing off its retries on those two connections. The 10.0 s stall was just under `RecordingUpload.finish`'s 10 s limit, so it got no fallback at all: that dictation took 12.5 s to the transcript.

## Fix

If the streamed upload hasn't answered 1 s after key-up, or fails, the trimmed FLAC now goes up too, on the dictation's warm connection. The job starts on whichever upload answers first, and the other is dropped. Uploads are free, and only one job is created, so a stall costs about 1 s plus a FLAC upload instead of up to 10 s. `AssemblyAIClient.firstUploadURL` holds the race, and its tests cover:

- a streamed upload in time;
- a stalled one;
- one that fails at once;
- a failed FLAC with a late streamed answer;
- both failing.

## The latency set's Dictionary

The rc0120 generator wrote `"learnedFrom": []`, but the app reads that key as a string. All 30 entries were dropped into `dictionaryEntries.unreadable` without a log line, so rc0120's L set and cancel test ran with an empty Dictionary. The fixed generator writes `"learnedFromList": []` and no `learnedFrom` key. After loading it, the Dictionary pane showed 30 entries and the writer request grew to 39,317 bytes.

Baseline from this run, 10 dictations with the real Dictionary, p50 / p90 (the writer fails, because the test key has no gateway):

| Measure | p50 | p90 |
|---|---|---|
| Key-up → transcript | 2650 ms | 3225 ms |
| Key-up → text | 3154 ms | 3716 ms |

## Review

Neon r1 (head daf2e3a): 82/100, one Medium and three Lows, all fixed. Cost: 80,603 tokens; agy weekly 37.88% → 37.35%.

- Medium: when both uploads failed and the FLAC failed first, the streamed upload's raw error was thrown. That error isn't a mapped `TranscriptionError`, so offline queueing and transient retries skipped it. Now the FLAC's error is thrown (it comes from `send`). The test covers both orders.
- Low: cancellation is now checked on entry, on every leg, and around the FLAC encoding.
- Low: the fallback upload's deadline is computed when the upload starts, not at key-up.
- Low: a non-positive or non-finite `after` no longer traps.

Neon r2 (head bde4ace): 96/100. All four r1 findings are closed and there are no new findings. Cost: 69,214 tokens; agy weekly 37.35% → 37.00%. GitHub's xcode-27 runners took no jobs from about 20:00Z to after 23:30Z on 2026-12-07. During that time the Mac mini ran `swift test` at bde4ace (608 executed, 0 failures) and both unsigned app builds. That run caught a Swift 6 `@Sendable` error in the new test, which is fixed in bde4ace.
