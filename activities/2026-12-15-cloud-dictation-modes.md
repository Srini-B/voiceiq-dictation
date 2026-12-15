# Cloud dictation modes, 15 December 2026

PR #303 switched the writer to the recording on 7 December. It kept AssemblyAI Realtime for drafts and fallback. PR #420 used those same turns to stop Mac dictation. PR #352 added Gemini without streaming.

The two providers now remember separate choices per device. AssemblyAI defaults to Live, Gemini to Standard. Standard waits until stop even to upload. AssemblyAI Live keeps the existing upload during recording for Detect and Universal-2. Deferring that upload would add the transfer to the wait after stop.

[Google's Live API](https://ai.google.dev/gemini-api/docs/live-api/live-transcribe) supports Gemini Transcribe Live 1. Verbatim final turns preserve the spoken command even when the recording uses Smart transcription. Google confirms individual turns, not the entire recording, so the live draft never substitutes for a failed Gemini recording. The [model page](https://ai.google.dev/gemini-api/docs/models/gemini-transcribe-live-1) gives the ten-minute limit and estimated token rates.

`DictationTranscriptTests` covers separate preferences, language limits, the Live setup message, interim and final commands, and a slow recording that contains more speech than its draft.

The Google WebSocket accepted the API key header and synthetic English PCM. With an English hint, `audioStreamEnd` produced “Send the report tomorrow. Finish now.” followed by `generationComplete` without `turnComplete`. With Detect and two seconds of silence, the same final arrived before the audio ended. Ending that already silent stream produced no further final. These were API checks outside the app.

Neon pass 1 on ff829803 scored 82 (weekly 7% to 6%, five-hour 94% to 88%, 171,409 input and 60,142 output tokens). A paused speaker could lose the draft waiting for another completion. VoiceiQ now collects final turns for 450 ms alongside the recording request and uses them only if the end message went out and the stream stayed healthy. The three Low findings covered that send race, settings notifications and the provider used to check draft eligibility.

Google sent `voiceActivity` with `ACTIVITY_END` and `audioOffset` after both a pause and an explicit stop. Because even the next speech-start event can arrive late, a Gemini draft requires the end offset to cover the last audible frame. Missing offsets or background noise can defer insertion to the recording. A confirmed stop never replaces the Gemini recording with a shorter draft when the command differs.

Neon pass 2 on 7ac5817d scored 93 (weekly 6% to 5%, five-hour 88% to 83%, 226,514 input and 39,902 output tokens). All earlier findings closed. The remaining Low, #429, showed that one noisy sample could hide a settled draft. The follow-up compares 10 ms RMS levels with `SpeechRange.trimFloor` across chunk boundaries and pads the last partial frame with silence for the calculation only.

On the Mac mini, `testGeminiDraftIgnoresBriefClickButWaitsForAudibleTail` failed with `live_incomplete` for the click before the fix. It passed after the fix, including both unconfirmed speech cases. The patched tree `801f957c` passed both app builds and 805 core tests with one keyboard layout skip. The follow-up used package tests and unsigned builds only.
