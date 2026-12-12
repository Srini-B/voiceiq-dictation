# 2026-12-12: Compare distant voices with Accelerate

Most examples in a library belong to other people. VoiceiQ now uses vDSP
to rule those out and takes the minimum without allocating a combined
array and a score array per person. Nearby voices keep the original Float
sum because even a rounding difference can change which speaker gets a name.

Compare release builds with `VOICE_BENCH=1 swift test -c release --package-path VoiceIQCore --filter testVoiceLibraryScan` using the same test on both revisions.
