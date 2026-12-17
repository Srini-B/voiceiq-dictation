# Quiet Live dictation at key-up

On December 17, the upstream watch flagged Hex 7aed8730. VoiceiQ had a similar discard path. A one-second capture with a 0.03 peak and a 0.029 room level clears neither the 0.06 peak nor the 6 dB separation check. Clearing the session cancels Live before it can return its words.

AssemblyAI and Gemini now report whether they received nonblank words under each stream's existing lock. Interim words can prevent a discard but cannot complete a transcript. The 0.2-second minimum still applies. Upload-only sessions have no stream and keep their existing checks.

The before-and-after check of the two peak conditions kept the one-second and 0.3-second spoken cases only after the fix. Both versions rejected the empty stream and a 0.19-second tap. [PR #437](https://github.com/Srini-B/voiceiq-dictation/pull/437) tracks the Apple test runs against the coordinator and both providers.
