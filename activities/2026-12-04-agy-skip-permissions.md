# agy: when `--dangerously-skip-permissions` is allowed (2026-12-04)

## Why
agy kept stopping on permission prompts in headless review runs and returned no output. The upstream-watch thread ran one Neon review with `--dangerously-skip-permissions` and plan mode to get past them.

## Decision (cyron, 2026-12-04)
The flag is a supported agy CLI option, not a modified harness, so the AGENTS.md agy rules allow it, but only when all of these hold:
- plan mode (read-only);
- a fresh throwaway clone of the repo;
- no secrets, API keys or real dictation or meeting data in that directory or reachable from it;
- the clone is deleted afterwards;
- that day's Telemetry check is done.

Otherwise, agy runs with its normal allow-list. AGENTS.md has the rule under the agy limits.
