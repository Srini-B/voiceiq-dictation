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

## Filtered runs

If a Mac mini run skips tests that fail only because of the machine, such as its ABC-India keyboard layout, its hi/ta language settings, iCloud defaults or the real clipboard, it doesn't count as the gate yet. Also run the skipped tests on the PR head and on the PR's main base, and post both results. If every skipped test gives the same result on both, the gate holds. If one passes on main and fails on the head, it's a regression. A hosted VoiceIQCore pass is also enough.

This came up first on #391 (750f7871). Its run skipped 22 tests, and some of them cover writer and rule paths that the PR changes.

On #391, one of the skipped tests, testEveryCaseTidiesAsExpected, runs three hi-IN dictations, and AGENTS.md says never test Hindi. So the main comparison was cancelled, and #391's gate stays hosted VoiceIQCore. A comparison run never includes a test that the language rule forbids. When that leaves a gap, hosted CI is the gate.

## Hindi fixtures in a Mac mini run (incident)

The unfiltered Mac mini Core run for #401 (8e55b93c) executed the existing offline cleanup fixtures, which include three hi-IN rows, plus the Tamil cases. AGENTS.md says never test Hindi. The run used stored fixture text and no live speech or provider calls, and it didn't affect the result. The #399 run excluded those tests, and hosted Core covered them.

From now on, a Mac mini Core run always excludes the hi-IN fixture tests and the routine Tamil cases. Hosted Core is the gate for those tests. Issue #402 tracks the conflict between the CI suite and the language rule.

## Stalled hosted Core

Set by the Space on 2026-12-14, after #391 waited about three hours. When a PR's hosted VoiceIQCore has been stuck in the queue for more than an hour, run the full Core suite on the Mac mini on the exact head. The only change allowed is removing the three stored hi-IN rows from testEveryCaseTidiesAsExpected, locally and never committed. Run the same edited suite on main. If the results match, the gate holds: post both results and the local edit as a PR comment, then merge. This replaces the earlier rule that made hosted Core the only gate for the language tests. #402 still tracks the permanent fix.
