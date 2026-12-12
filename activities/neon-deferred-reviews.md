# Neon reviews deferred for quota

cyron's rule (2026-12-11, AGENTS.md): when Neon's quota is out, merges and releases go ahead on the other gates, and the reviews they skipped run when the quota is back. Findings are fixed in a follow-up release.

Each row is one skipped review. When it runs, fill in the score and the follow-up, and keep the row.

| PR or range | Merge SHA | Skipped on | Gates it passed instead | Review result | Follow-up |
|---|---|---|---|---|---|
| Release 0.13.0 Neon Lows (869c03b5), reviewed but not fixed | 869c03b5 | 2026-12-08 | Neon 93, 0 High, 0 Medium | 4 Low | Meeting and keyboard gaps thread |
| #350 Writer: in-between edits, take-backs on Cohere and with field text | 8370155f | 2026-12-11 | CI green on c4e24b18 (VoiceIQCore tests, App build, iOS build); ValidationGateTests cases that fail without the fix; review bots: none open (CodeRabbit rate-limited); real Cohere and STT-3.7 transcripts through the PR prompt and gate on OpenRouter gpt-6-luna; signed-app writer check left to the release check (test key has no LLM Gateway) | | |
| #347 On-device dictations draft, then swap | e3bfb7dc | 2026-12-11 | CI green on 1b7c9f7a; Mac mini swift test 638 tests, 0 failures; DraftInsertTests fail 5 assertions on main; CodeRabbit no actionable comments; signed app in test mode: draft then swap (writing on), once (Off); real writer rewrite not checked (test key has no LLM Gateway) | | |
| PR #349, 0.13.0 known gaps (meeting Lows, F3, "Conversations", keyboard quote spacing) | aada8e82 | 2026-12-11 | CI green on 2ebfe87d; 5 tests fail before their fixes; Mac mini swift test 640/0 failures, KeyboardTests 109/109, unsigned builds; signed app in test mode (F3 call, Play, keyboard); CodeRabbit no actionable comments | | |
| #351 spelling notes without commas and on screen | d3fd9b86 | 2026-12-11 | CI green (run 48694861191); 6 new tests fail on main; GPT-6 Luna via OpenRouter 12/12 on WMIR and Smith; Mac mini test-mode check ran (control held; checks 1–2 not shown: STT joined the words, no gateway balance); CodeRabbit rate-limited | | |
| #348 Mac Dictionary: adaptive grid of cards, editor kept in view | 9727f927 | 2026-12-11 | CI green on cbcc8c5b (VoiceIQCore tests, App build, iOS build); layout only in the app target, no testable logic; Mac mini signed app in test mode on 9269e8d8, 375bba8d and cbcc8c5b: 4 columns at 1400 pt, 2 at 880, equal card heights, ⋯ menu and right-click, Prioritize, edit with 3 heard-as, Delete, bottom-row editor and Add a heard-as kept in view; CodeRabbit rate-limited, no comments | | |
| #347 On-device dictations draft, then swap | squash of #347 | 2026-12-11 | CI green on 1b7c9f7a; Mac mini swift test 638 tests, 0 failures; DraftInsertTests fail 5 assertions on main; CodeRabbit no actionable comments; signed app in test mode: draft then swap (writing on), once (Off); real writer rewrite not checked (test key has no LLM Gateway) | | |
| Gemini Transcribe 1 provider (PR #352) | c96788e8 | 2026-12-11 | CI green on 0b249cad (VoiceIQCore tests, App build, iOS build); Mac mini swift test and unsigned VoiceIQ and VoiceIQiOS builds; 9 GeminiClientTests on documented reply shapes (no live key); review bots: none open (CodeRabbit rate-limited); signed app in test mode: Settings screens and a rejected Gemini key checked at eb7653e0 |  |  |
| [#355 Dictionary names and spelling notes](https://github.com/Srini-B/voiceiq-dictation/pull/355) | squash of #355 | 2026-12-12 | Weekly quota exhausted. See the PR for CI and bot results and [the engine replays](2026-12-12-dictation-name-evidence.md) for the Mac checks. | | |

The quota resets on 2026-12-13 at 00:38 UTC. The release thread's schedule runs the pending reviews after that.
| #353 Info.plist drift fix and CI check | 64cf05e4 | 2026-12-11 | CI green on 2e3f4ec6 including the new drift step (xcodegen output matches the committed plists); CodeRabbit rate-limited, no comments; shipped 0.13.0 Mac ZIP already carries the key | | |
