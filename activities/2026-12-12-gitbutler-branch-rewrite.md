# GitButler branch rewrite on the Mac mini (2026-12-12)

## What happened

At 13:01:15 IST, the 0.15.0 pre-check thread cleaned up after itself on the shared Mac mini with `but branch delete check141-f3a3`. GitButler operation 150688ee also rewrote five other threads' linked branches and left nine conflicts. main and every PR branch on GitHub were untouched.

| Branch | PR | Tip before | Tip after | Recovery |
|---|---|---|---|---|
| time-fixed-a6cc | #365 | 8e2d7f0b | 1e363a0f | Restored to 8e2d7f0b with an isolated reset; its signed checks had used the pre-rewrite binary |
| verify366-8953 | #366 | 63f357d0 | 97195e18 | Recreated from origin; local results and signed build discarded and rerun |
| verify367-8953 | #367 | 928704f9 | 38eaaffb | Uncommitted red-test edit saved outside; recreated; no checks had run |
| verify368b-9403 | #368 | 172a3cfd | ff2235c7 | Restored to 172a3cfd; jobs were still queued |
| verify369b-9403 | #369 | 9da2c0d1 | 926c3098 | Restored to 9da2c0d1; jobs were still queued |

## Why it was handled this way

Workspace-wide undo doesn't reliably restore linked worktrees, and one tree held an uncommitted edit, so each owner reset only its own branch to its origin tip.

## Rule

AGENTS.md now forbids `but branch delete` and other workspace-rewriting `but` commands on a shared Mac while other worktrees exist; use `git worktree remove`, `git worktree prune` and `git branch -D`.
