# CI backlog on the xcode-27 runners (2026-12-03)

## What happened
- CI looked stalled: 45 CI runs were queued and none were in progress. Main's
  head fbd61c1d showed "iOS build: failed".
- That failure was a cancellation. The iOS job was queued from 15:07 to 16:45
  UTC and never got a runner. No step ran. The App build and VoiceIQCore tests
  jobs in the same run passed.
- It was not an outage. githubstatus.com showed Actions operational with no
  incidents. Jobs still got runners: eight started between 16:57 and 18:04
  UTC, about one at a time.
- Billing could not cause this. The repository is public, so GitHub-hosted
  runner minutes are free. No spending limit or payment applies.
- Cause: the PR threads push often, and every push queued a full three-job
  macOS run that kept waiting after a newer push superseded it.
  fix/0.10.0-neon-mediums alone had 22 queued runs. They all shared the
  account's small macOS concurrency allowance. Jobs that waited about 1.5 to 2
  hours were cancelled without a runner. Our working explanation is that this
  is the image's queue limit; GitHub does not document the timeout.

## What we did
- Cancelled 32 queued runs: each was an older push to a branch that had a
  newer run queued. Kept the newest run on each of 15 open branches.
- Reran only the failed job on main's fbd61c1d run.
- ci.yml now has a concurrency group. A new push to a pull request cancels
  that pull request's older run. Pushes to main each keep their own run and are
  never cancelled, so every main commit still gets CI. release.yml is
  unchanged.

## Rollback
Remove the `concurrency:` block from .github/workflows/ci.yml.
