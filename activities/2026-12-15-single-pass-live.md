# One transcription for Live dictation

On 15 December, cyron chose to trade some recognition accuracy for a single transcription in Live. Starting a recording job alongside the stream could bill both even when the stream finished first. VoiceiQ now waits up to four seconds for a complete live result before starting a recording job. Cancelling the dictation skips that job.

Saved choices survive the update. With no saved choice, both providers use Standard so no audio leaves before stop. AssemblyAI Detect and Universal-2 still upload during Live without opening a speech stream. Gemini's Transcription alone uses [Smart live transcription](https://ai.google.dev/gemini-api/docs/live-api/live-transcribe#smart-transcription). Each final replaces the previous text, including spoken edits.

`DictationTranscriptTests` checks recording requests, cancellation, final speech coverage, Smart edits and saved choices. See the PR for the Mac and CI results. Choose Standard to return to recorded transcription without a stream.
