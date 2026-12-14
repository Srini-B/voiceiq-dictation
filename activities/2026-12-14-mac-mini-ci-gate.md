# Mac mini CI gate when hosted macOS runners stall

2026-12-14. Decided by the Space, under cyron's rule to unblock stalled work. Applied by the release owner.

## Rule

Sometimes a PR's hosted CI stays queued for more than an hour because no GitHub-hosted macOS runner is available, while no job has failed. In that case, run the same three CI jobs on lobsters-mac-mini, on the exact PR head: VoiceIQCore tests, App build and iOS build. Use the commands from .github/workflows/ci.yml, and take a `scripts/mac-queue.sh` merge slot first.

- If all three pass, that counts as the CI gate.
- Post a PR comment with the commands, the head SHA and each job's exit code, then merge. The Neon gate still applies.
- If hosted CI finishes later and fails, fix the failure like any other finding.
- Only one PR's CI runs on the Mac mini at a time.

## Why

Three PRs had passed Neon and were blocked only by hosted runners that never picked up their jobs: #391, #401 (Beacon pill) and #399 (FluidAudio 0.18.7). The same shortage stalled the 0.16.0 publish job.

## First use

The order is #391, then #401, then #399. Each owner thread messages the next one when its run finishes.
