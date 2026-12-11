# Neon reviews deferred for quota

cyron's rule (2026-12-11, AGENTS.md): when Neon's quota is out, merges and releases go ahead on the other gates, and the reviews they skipped run when the quota is back. Findings are fixed in a follow-up release.

Each row is one skipped review. When it runs, fill in the score and the follow-up, and keep the row.

| PR or range | Merge SHA | Skipped on | Gates it passed instead | Review result | Follow-up |
|---|---|---|---|---|---|
| Release 0.13.0 Neon Lows (869c03b5), reviewed but not fixed | 869c03b5 | 2026-12-08 | Neon 93, 0 High, 0 Medium | 4 Low | Meeting and keyboard gaps thread |
| #351 spelling notes without commas and on screen | (squash of #351) | 2026-12-11 | CI green (run 48694861191); 6 new tests fail on main; GPT-6 Luna via OpenRouter 12/12 on WMIR and Smith; Mac mini test-mode check ran (control held; checks 1–2 not shown: STT joined the words, no gateway balance); CodeRabbit rate-limited | | |

The quota resets on 2026-12-13 at 00:38 UTC. The release thread's schedule runs the pending reviews after that.
