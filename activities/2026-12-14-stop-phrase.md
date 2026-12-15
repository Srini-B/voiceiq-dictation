# Stop phrase, 2026-12-14

The Mac watches completed AssemblyAI turns, not provisional words. A session ID check prevents late callbacks from stopping the next recording. If the recording transcriber disagrees on the command, the writer gets the live text without it. `StopPhraseTests` covers repeated phrases, punctuation and word boundaries.

On December 15, the branch moved to the 0.18.0 base. The coordinator test sends a stop during a held recording, one from an unrelated session and two for the current hands-free session. Only the first matching hands-free stop should finish the recording. The transcript tests distinguish the recording’s better name spelling from a misheard command.

Review of `c7729240` found that History could put the command back and that saying only the command could show a failure. A voice stop now records the phrase and preceding text in `meta.json` for retry and recovery, including a later on-device decode. A command alone ends before transcription and leaves no retryable recording.

Review of `60a00449` found that the Talk key stayed locked until transcription ended. A matching voice stop now resets the key immediately. The regression test holds the first transcription open, starts another dictation with one press and checks that both results arrive in order.

On December 15, `bd3129c3` passed CI and the Mac Core suite (758 tests, one skipped). The signed test app showed Off, remembered “finish now” and returned to Off when cleared. The test used silence, not a live AssemblyAI command.

Neon scored that revision 74/100 (four Medium, two Low, 319,920 tokens, `voiceiq-c54f-417.json`). Joining turns could turn two questions into a stop. Only a new final turn can now trigger a command. The matcher keeps compound words intact and removes punctuation that introduced the command. Gemini Smart retries strip the command before Dictionary replacements. The Mac pane and the listener share one settings key.

A command alone now cancels capture. Publishing a silent History update before capture closed could delete open audio under Never keep audio. The coordinator writes the discard decision only to disk until capture closes. The recovery test restores that snapshot and checks the SQLite index and recording folder after a simulated restart.

[Codex found a missing word boundary](https://github.com/Srini-B/voiceiq-dictation/pull/417#discussion_r4924841450) on `93d42f24`. We tried Foundation word segmentation on `55c69797`. CI and both unsigned builds passed. Mac Core passed 763 tests with one keyboard layout skip. The old recovery scanner left a row and folder and called transcription once for a command alone. The revised scanner discarded it without transcription.

Neon scored `55c69797` 86/100 (237,339 tokens, `voiceiq-c54f-417b.json`). It closed all earlier findings but found two gaps in segmentation: decimals earlier in a turn and a Latin command after Chinese text. We removed segmentation and kept trailing commands after separators. [Issue #419](https://github.com/Srini-B/voiceiq-dictation/issues/419) tracks support for commands without a separator.

`4c15f324` passed hosted CI and all 13 focused Mac tests. Neon scored it 86/100 (311,161 tokens, `voiceiq-c54f-417cut.json`). A curly apostrophe in the setting could miss a straight one in speech. A quoted command after a Chinese comma could leave both the comma and the opening quote. We deferred #417 for 0.19.0. The follow-up compares both sides with the same apostrophe spelling and uses one separator list for quoted and unquoted commands. It keeps the original text for insertion. Segmentation remains deferred.

On December 15, #420 merged at `ac6f7632` after Neon scored `e55d30db` 94/100 (222,333 tokens, `voiceiq-c54f-420.json`). The previous matcher failed nine assertions. All eight focused tests passed on the new matcher. Mac Core passed 786 tests with one keyboard layout skip. CI and both unsigned builds passed.

The release owner requested a separate fix for two Low findings in #421. Trimming spaces could expose and remove a closing quote from the dictated text. Codex also found that a space or parenthesis inside a quoted command could leave a stray opening quote. The matcher checks the quote once. If separators come between it and the command, the command needs its own closing quote. A Chinese sentence ending can precede the quote without being removed itself.

Neon scored `c5893f2b` 84/100 (76,904 tokens, `voiceiq-c54f-422.json`). The two earlier cases passed, but a command touching a closing quote could remove it in `她说"好。"停止。`. The release owner deferred #422 and #421 for 0.20.0. The local correction requires a matching straight quote after the command when the quote before it follows sentence or clause punctuation. Only whitespace or an opening delimiter permits an unmatched straight quote directly before the command.
