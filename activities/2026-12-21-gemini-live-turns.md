# Gemini Live after a pause

Neon's 21 December review of #434 found two cases where Gemini Live could cost more than necessary.

If Gemini starts a new phrase without sending a final result for the last one, VoiceiQ can no longer trust the stream. The receiver now throws at that point. Its existing cleanup stops audio uploads, closes the connection and wakes any waiting stop request. The local recording continues until the user stops it.

An empty Verbatim result is different. Gemini answered, but found no words to add. VoiceiQ now accepts that result before or after the end marker without changing earlier words. Smart still treats an empty replacement as a deletion.

`testGeminiMissingFinalFailsOnNextStart` covers both modes. `testGeminiEmptyVerbatimFinalPreservesEarlierWords` covers both event orders. The pull request records the Mac results and review.

Neon scored [#446](https://github.com/Srini-B/voiceiq-dictation/pull/446) 94 and found one more case. Gemini can send a blank final before the end marker without first sending a start marker or interim words. The follow-up uses the same turn transition for every final. `testGeminiEmptyVerbatimFinalWithoutStartAllowsNextPhrase` checks that the blank adds no speech and the next phrase still reaches the draft.
