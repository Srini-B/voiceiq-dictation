# Neutral voice, 2026-12-14

Hex’s Neutral voice inspired this option. The first version asked VoiceiQ’s writer for a neutral rewrite and checked it against the transcript.

Before rebase, the writer test failed nine assertions against the previous service and passed on `5a3ae53a`. The Core suite passed on rerun after a temporary audio file cleanup failed. Both builds passed. Signed, notarized build 103 started with Neutral voice off and saved the enabled setting in test mode.

On December 15, Neon scored `1fe49323` 58/100 (241,303 tokens). The check rejected valid spellings, corrections, list layout and formatted numbers. Codex also flagged ordinary contractions and spoken formatting commands. `8e0d8817` passed CI but its correction patch did not address the wider problem.

For the second pass, we removed the prompt change and the extra verifier. The same writer request now serves both settings. VoiceIQCore expands a fixed list of English words locally after the ordinary checks and replacements. Mac and iPhone share the switch. Turning it off restores ordinary writer output.

No paid writer evaluation was authorized. Needs a check (for cyron): three real dictations with Neutral voice on.
