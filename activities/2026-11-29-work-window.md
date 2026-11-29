# 2026-11-29: work window and twice-daily releases

## Decision (cyron)

From the release on 2026-11-30 at about 06:00 IST, agents work only from 22:00 to 07:00 IST (16:30–01:30 UTC). The window is open on the nights that end Monday to Friday morning, so there's no work at the weekend. Outside the window everything pauses until the next night. Releases may go out up to twice a day inside the window, when something is worth shipping; otherwise they slip to the next slot. The release owner decides, and urgent fixes ship whenever needed inside the window.

AGENTS.md has the rule, how to stop cleanly at 07:00 IST and the release cadence. It replaces the earlier rule of at most one release a day (PR #113's cadence).

## How it's applied

- **Release check schedule:** it fires at about 23:00 and 06:00 IST on Sunday to Friday. A firing outside the window (Sunday 06:00 or Friday 23:00 IST) is a no-op.
  - The 23:00 IST run ships what landed during the day's work, or sets the cut for the morning release.
  - The 06:00 IST run ships what the night produced, so cyron has a fresh build in the morning.
- **Other scheduled runs:** the upstream watch, for example, moves into the window too.
- **Stopping at 07:00 IST:** a run stops on a clean state. Locks and queue tickets are released, simulators are shut down, and test-mode defaults are restored. Unfinished work is pushed, with its next step written down.

## First release under the rule

The combined release on the morning of 2026-11-30 IST is the last one before the rule takes effect:
- **Cut:** at 03:00 IST (21:30 UTC, 29 Nov). Anything merged by then is in.
- **Pass 2:** runs on the signed build, about 2.5 hours.
- **Release:** pushed at about 06:00 IST (00:30 UTC) and live before 07:00 IST.

Work that misses the cut goes to the next slot, 23:00 IST on Monday 30 Nov.
