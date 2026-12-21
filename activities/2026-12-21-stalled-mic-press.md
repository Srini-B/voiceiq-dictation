# Stalled Mac microphone starts, 2026-12-21

Blurt `1332679` prompted a check for a blocked main thread. VoiceiQ already starts the engine off the main actor. A synthetic Mac capture held inside `start` left the main actor responsive, but the press still showed warming after six seconds. Cancelling and pressing again left the second press waiting for the first graph to stop.

The Mac coordinator now gives each press five seconds, including time behind a previous start. Key-up during startup keeps the same deadline. The existing no-audio error ends the press. Cancellation cleanup closes the stream immediately and waits for the real start to return before stopping the graph. This cannot unblock Core Audio itself. Starting another graph in parallel would risk two recordings.

All three held-start tests failed before the deadline change. The 54 coordinator tests then passed. Neon flagged a late stop that could put ten seconds of audio into History after a failed start. A timeout no longer keeps audio on duration alone. An ordinary long cancellation still offers Retry.
