# Stop phrase, 2026-12-14

The Mac watches completed AssemblyAI turns, not provisional words. A session ID check prevents late callbacks from stopping the next recording. If the recording transcriber disagrees on the command, the writer gets the live text without it. `StopPhraseTests` covers repeated phrases, punctuation and word boundaries.

On December 15, the branch moved to the 0.18.0 base. The coordinator test sends a stop during a held recording, one from an unrelated session and two for the current hands-free session. Only the first matching hands-free stop should finish the recording. The transcript tests distinguish the recording’s better name spelling from a misheard command.
