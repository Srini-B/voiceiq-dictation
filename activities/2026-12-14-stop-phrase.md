# Stop phrase, 2026-12-14

The Mac watches completed AssemblyAI turns, not provisional words. A session ID check prevents late callbacks from stopping the next recording. If the recording transcriber disagrees on the command, the writer gets the live text without it. `StopPhraseTests` covers repeated phrases, punctuation and word boundaries.

On December 15, the branch moved to the 0.18.0 base. The coordinator test sends a stop during a held recording, one from an unrelated session and two for the current hands-free session. Only the first matching hands-free stop should finish the recording. The transcript tests distinguish the recording’s better name spelling from a misheard command.

Review of `c7729240` found that History could put the command back and that saying only the command could show a failure. A voice stop now records the phrase and preceding text in `meta.json` for retry and recovery, including a later on-device decode. A command alone ends before transcription and leaves no retryable recording.

Review of `60a00449` found that the Talk key stayed locked until transcription ended. A matching voice stop now resets the key immediately. The regression test holds the first transcription open, starts another dictation with one press and checks that both results arrive in order.
