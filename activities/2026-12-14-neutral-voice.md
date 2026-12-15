# Neutral voice, 2026-12-14

Hex’s Neutral voice inspired this option. The first version asked VoiceiQ’s writer for a neutral rewrite and checked it against the transcript.

Before rebase, the writer test failed nine assertions against the previous service and passed on `5a3ae53a`. The Core suite passed on rerun after a temporary audio file cleanup failed. Both builds passed. Signed, notarized build 103 started with Neutral voice off and saved the enabled setting in test mode.

On December 15, Neon scored `1fe49323` 58/100 (241,303 tokens). The check rejected valid spellings, corrections, list layout and formatted numbers. Codex also flagged ordinary contractions and spoken formatting commands. `8e0d8817` passed CI but its correction patch did not address the wider problem.

For the second pass, we removed the prompt change and the extra verifier. The same writer request now serves both settings. VoiceIQCore expands a fixed list of English words locally after the ordinary checks and replacements. Mac and iPhone share the switch. Turning it off restores ordinary writer output.

Neon scored `99565c80` 76/100 (112,526 tokens). All first-pass findings closed. Hosted CI passed and Mac Core reported 753 tests, zero failures and one keyboard-layout skip. The signed Mac and iPhone simulator settings checks passed on `0c6daa34` with the earlier caption.

Negative contractions broke word order in questions, and informal words could be names. The narrower version keeps only 12 pronoun contractions. It protects matching Dictionary spans and no longer infers code from punctuation or treats single apostrophes as quotation marks. [Issue #413](https://github.com/Srini-B/voiceiq-dictation/issues/413) tracks the deferred words. Release inclusion awaits cyron’s decision.

After 0.23.0, work resumed on #413 from `9c6625ad`. Cyron chose the fuller option. It checks for a subject before a negative contraction rather than guessing where a sentence ends. Informal words need context, such as a following verb for “lemme.” The tests cover the six second-pass findings, including apostrophes and punctuation in prose. The switch only affects dictations. It leaves #435’s typed edits alone.

On `030313cb`, the signed, notarized Mac app in test mode and the iPhone 17 Pro simulator on iOS 27 both started with Neutral voice off. The switch stayed on after leaving and reopening Dictation settings and switched back off. The Mac mini restored build 100 and its original preferences. All 12 focused tests passed. The two earlier implementations failed 20 and 19 assertions. The quote fix on `ff5b4659` passed the same suite with three added cases that failed on `030313cb`.

No paid writer evaluation was authorized. Needs a check (for cyron): three real dictations with Neutral voice on.
