# Cloud dictation modes, 15 December 2026

PR #303 switched the writer to the recording on 7 December. It kept AssemblyAI Realtime for drafts and fallback. PR #420 used those same turns to stop Mac dictation. PR #352 added Gemini without streaming.

The two providers now remember separate choices per device. AssemblyAI defaults to Live, Gemini to Standard. Standard waits until stop even to upload. This also applies to AssemblyAI Detect and Universal-2, which previously uploaded while recording.

[Google's Live API](https://ai.google.dev/gemini-api/docs/live-api/live-transcribe) supports Gemini Transcribe Live 1. Verbatim final turns preserve the spoken command even when the recording uses Smart transcription. Google confirms individual turns, not the entire recording, so the live draft never substitutes for a failed Gemini recording. The [model page](https://ai.google.dev/gemini-api/docs/models/gemini-transcribe-live-1) gives the ten-minute limit and estimated token rates.

`DictationTranscriptTests` covers separate preferences, language limits, the Live setup message, interim and final commands, and a slow recording that contains more speech than its draft. These fixtures do not verify a funded Google account.
