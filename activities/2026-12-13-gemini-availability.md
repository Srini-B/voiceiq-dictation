# Gemini activation and meeting retries

The deferred review of #352 found four release blockers. On the Mac mini,
`swift test --package-path VoiceIQCore --filter 'SettingsLiveUpdateTests|GeminiClientTests'`
at `f308ff80` failed five tests before the fixes. The Mac activation filter
missed Gemini key and provider changes. Neither provider switch woke waiting
meetings. A synthetic request reached 929.1 seconds with seven speaker clips.
Polling turned offline into timeout and made two GETs despite a 60-second
Retry-After and a 10-second deadline.

The Mac now checks the same key and provider changes as Settings. Meetings
retry on provider switches as well as key saves, subject to the existing
key and busy checks. Gemini counts silence in the window budget. Its cache
uses v9 because v8 indices can refer to different audio. An interrupted
Gemini meeting may need to retranscribe old windows once. AssemblyAI keeps
its existing boundaries and cache. The poll loop owns the retry delay so
the transport cannot retry inside it. See the PR for the Apple checks and
Neon result.
