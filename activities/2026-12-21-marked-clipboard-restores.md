# Marked clipboard restores

The deferred review of #438 found that concealed and auto-generated copies
could become shareable after a paste. [PR #445](https://github.com/Srini-B/voiceiq-dictation/pull/445)
uses the same three marker types when saving a copy and choosing its restore options.

The [first review](https://github.com/Srini-B/voiceiq-dictation/pull/445#issuecomment-7908666871)
found that a provider could declare a marker without supplying its bytes.
The snapshot now keeps that marker with empty data. The regression uses a
private pasteboard with a marked second item and a provider that supplies no data.
