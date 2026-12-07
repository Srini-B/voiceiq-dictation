# Dictation: upload while recording, polls near the finish (2026-12-07)

The release thread asked for less wait after key-up on the non-live path, for the release after 0.12.0, without a different transcript. Its 0.12.0 check on a signed build measured key-up to transcript at p50 3.53 s and p90 3.91 s: a FLAC upload of about 1.0 s, then 3–5 polls 0.6–0.7 s apart.

## Where the time went

Measured from this orb in Chennai (Tata, 0.27–0.33 s round trip to api.assemblyai.com) on the synthetic gTTS clips of eval/dictation/prerecorded.py, with ASSEMBLYAI_TEST_API_KEY. Medians over 59 clips (mostly 4–9 s, three of 27–30 s):

| Step | Time |
|---|---|
| Upload of the FLAC | 1.02 s (a 2 KB upload: 0.28 s) |
| Job creation | 0.30–0.40 s (one round trip) |
| Job start to the poll that sees it done | 1.96 s |

- The upload's cost is TCP slow start over a long round trip, not bandwidth. A 2 KB upload takes one round trip, and a 100–300 KB FLAC takes about four.
- Sent at real-time pace while recording (chunked), the upload answers 0.27 s after its last byte. Three clips checked by hand, then all 59 in the eval.
- AssemblyAI accepts a WAV whose RIFF and data sizes are unknown (0xFFFFFFFF), and transcribes it as it does the FLAC.
- Polling every 0.1 s showed the job done 1.3–1.8 s after it starts, whatever the clip's length up to 30 s. The old schedule saw it at 1.85 s or 2.64 s.
- Overlapping polls fired every 0.1 s, without waiting for the previous one, saved another 0.19 s at p50 (16 clips: 1.73 s against 1.92 s) for about twice the polls. Not taken: the gain is small next to the upload's.

## No-polling option: the Sync API

AssemblyAI's Sync API (`sync.assemblyai.com/v1/transcribe`, one request, no upload or polling) answered in 0.80 s p50 and 0.98 s p90 on the same clips. It runs only Universal-3.6 Pro, not STT-3.7, and is $0.30/hr against $0.21/hr. On the same 59 clips it scored names 67.3 against STT-3.7's 75.2, with the same controls (88.5) and WER 5.27 % against 4.36 %. That is a worse transcript, so dictation stays on STT-3.7. The live variant (`/v1/transcribe/live`, upload while recording) wasn't measured, because it runs the same model.

## Change

- `RecordingUpload` streams the dictation to `v2/upload` from key-down: a WAV header of unknown size, then the PCM as it is recorded.
- At key-up the job starts on its `upload_url`. If the upload failed or doesn't answer within 10 s, the trimmed FLAC goes up as before.
- `LiveDictation` carries the upload and the realtime stream. Detect and Universal-2 languages upload too, though they don't stream.
- Dictation polls start 0.9 s after the job and come 0.1 s apart (each also waits a round trip) for 4 s, then grow by a quarter to 1 s.

## Before and after

eval/dictation/prerecorded.py, arm `pr` (the app up to 0.12.0) against `pr-live` (this change: the WAV streamed at real-time pace, key-up at its last byte, then the new polls). The two runs were made one after the other on the same 59 clips; latency is key-up to the completed transcript.

| Run | Arm | p50 | p90 | Names | Controls | WER |
|---|---|---|---|---|---|---|
| speed-before | pr | 3.54 s | 4.66 s | 75.2 | 88.5 | 4.36 % |
| speed-before | pr-live | 2.51 s | 3.21 s | 77.2 | 88.5 | 3.96 % |
| speed-final | pr | 3.39 s | 4.09 s | 77.2 | 88.5 | 4.06 % |
| speed-final | pr-live | 2.53 s | 3.28 s | 76.2 | 88.5 | 4.23 % |

- `pr-live` gets the same transcript as `pr`. It differed on 2 and 4 of 59 clips in the two runs, against 3 of 59 between two `pr`-style uploads of the same FLAC (`pr` and `pr-poll` in speed-before), which is the model's own variation.
- The poll schedule alone (`pr-poll`) moved p50 3.54 → 3.27 s and p90 4.66 → 3.86 s in speed-before. In speed-final the poll step's median was the same either way (1.96 s, 1.94 s), so most of the gain is the upload's.
- With the writer's p50 of 0.87 s from the release check, key-up to text should go from about 4.4 s to about 3.4 s at p50. That is an estimate: the app itself was not timed.

## Cost

- The streamed WAV isn't trimmed of leading and trailing silence, so a job bills from key-down to key-up. That is roughly 0.5–1 s more per dictation, at $0.21/hr: under ₹0.01 a dictation, a few rupees a month.
- The upload itself is free. The STT calls for this work came to about 40 minutes of audio, about $0.20.

## Not checked

- The Swift upload ran only in CI's unit tests, against a local server: one test checks the streamed body and the returned URL, one that a refused upload fails so the FLAC goes up.
- The signed app was not timed. The next release check should time key-up to transcript and to text, the same way as for 0.12.0.

## Neon review

Neon reviewed PR #319 (3ae81096) and scored it 74/100: three Mediums and two Lows. Cost: 112k input and 44k output tokens; gemini-weekly 0.681 → 0.672. All five are fixed:

- An upload nobody finished or cancelled stayed alive for up to an hour. The session held the upload as its delegate. Now a separate delegate holds the upload weakly, and `deinit` cancels the task, invalidates the session and closes the stream. A test checks that an abandoned upload goes away.
- After a failure, samples kept piling up in memory, and the task and stream stayed open. Now a failed or cancelled upload cancels its task, invalidates its session, closes its stream and drops later samples.
- The quick polls ignored a 429, an offline answer and errors, which cost about 30 requests in 3 s. Now any of those ends the quick polls. A 429 waits for its Retry-After, or 1 s without one; the others wait at least 0.25 s.
- A second request for the body (a redirect or a retried connection) could send an empty body. Now it fails the upload, so the FLAC goes up.
- The test server's chunked parser returned before the last chunk's line end arrived.

Neon re-reviewed PR #319 (6d3ab353) and scored it 95/100, with all five findings closed. Cost: 38k input and 22k output tokens; gemini-weekly 0.660 → 0.656. Its one new Low is fixed: the abandoned-upload test waited no time for queued writes that briefly hold the upload, so it could fail by chance under load. It now waits up to 0.5 s before checking.
