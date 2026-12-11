# Neon reviews deferred for quota

cyron's rule (2026-12-11, AGENTS.md): when Neon's quota is out, merges and releases go ahead on the other gates, and the reviews they skipped run when the quota is back. Findings are fixed in a follow-up release.

Each row is one skipped review. When it runs, fill in the score and the follow-up, and keep the row.

| PR or range | Merge SHA | Skipped on | Gates it passed instead | Review result | Follow-up |
|---|---|---|---|---|---|
| Release 0.13.0 Neon Lows (869c03b5), reviewed but not fixed | 869c03b5 | 2026-12-08 | Neon 93, 0 High, 0 Medium | 4 Low | Meeting and keyboard gaps thread |
| PR #349, 0.13.0 known gaps (meeting Lows, F3, "Conversations", keyboard quote spacing) | the squash of #349 on main | 2026-12-11 | CI green on 2ebfe87d; 5 tests fail before their fixes; Mac mini swift test 640/0 failures, KeyboardTests 109/109, unsigned builds; signed app in test mode (F3 call, Play, keyboard); CodeRabbit rate-limited, no comments | | |

The quota resets on 2026-12-13 at 00:38 UTC. The release thread's schedule runs the pending reviews after that.
