# 28 Dec 2026: Missing first Mac meeting mic buffer

Transcripted #2797 prompted a synthetic check. On `015f6ca3`, the Mac mini
ran `swift test --package-path VoiceIQCore --filter testLateFirstMicBufferKeepsRemoteTimeline`.
The remote tap accepted 80,000 frames before the first mic buffer, but the
mic requested zero padding (exit 1). Its audio would start five seconds early.
This reproduces VoiceiQ's handling of the gap, not a physical driver failure.

The mute monitor previously read only route and mute properties. Use its
one-second tick to warn after five seconds without the first buffer on each
started input. Keep the system tap running and use the same active clock for
startup, input replacement and resume. Never infer failure from volume or
restart a working remote recording. No call detection changes.

On the Mac mini, the same base plus Swift patch `5eeeb7d5` passed all 60
capture, mute and metering tests, including the 80,000-frame regression,
digital silence, quiet input, excluded dictation, pause and replacement input.
The unsigned Mac build passed. SwiftUI component renders showed the warning
only for missing buffers, with the controls intact. No app installation,
hardware capture or real call. Keep this separate from the 0.30.0 release.
