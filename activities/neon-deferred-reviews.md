# Neon reviews deferred for quota

cyron's rule (2026-12-11, AGENTS.md): when Neon's quota is out, merges and releases go ahead on the other gates, and the reviews they skipped run when the quota is back. Findings are fixed in a follow-up release.

Each row is one skipped review. When it runs, fill in the score and the follow-up, and keep the row.

| PR or range | Merge SHA | Skipped on | Gates it passed instead | Review result | Follow-up |
|---|---|---|---|---|---|
| Release 0.13.0 Neon Lows (869c03b5), reviewed but not fixed | 869c03b5 | 2026-12-08 | Neon 93, 0 High, 0 Medium | 4 Low | Meeting and keyboard gaps thread |
| #350 Writer: in-between edits, take-backs on Cohere and with field text | squash of #350 | 2026-12-11 | CI green on c4e24b18 (VoiceIQCore tests, App build, iOS build); ValidationGateTests cases that fail without the fix; review bots: none open (CodeRabbit rate-limited); real Cohere and STT-3.7 transcripts through the PR prompt and gate on OpenRouter gpt-6-luna; signed-app writer check left to the release check (test key has no LLM Gateway) | | |

The quota resets on 2026-12-13 at 00:38 UTC. The release thread's schedule runs the pending reviews after that.
