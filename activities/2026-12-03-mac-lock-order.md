# Mac mini: queue slot before app lock (2026-12-03)

## What happened
A speaker-naming runner deadlocked on the Mac mini:
- One thread held the app lock while it waited for a queue slot.
- The runner's finished build held a queue slot while it waited for the app lock.

The runner had already waited about 4.5 hours for its turn. It broke the
deadlock by giving up its slot.

## Decision
- Lock order is now fixed: take the queue slot first, then the app lock.
- `scripts/mac-queue.sh wait` refuses, with exit 4, when the owner holds the
  app lock and has no running job. The check runs under the queue lock
  after expired tickets are dropped. A job that already runs can still refresh
  its ticket while it holds the lock, because refreshing doesn't wait.
- Short tasks that need only the app lock, such as changing defaults or a
  quick relaunch, still skip the queue. They can't take part in the deadlock
  because they never wait for a slot.
- Breaking one of the two waits is enough to rule out the cycle, so the app
  lock itself is unchanged.

## Neon review, round 1 (85, 1 Medium, 3 Low)
- Medium: the guard ran only when joining. An owner could take the app lock
  while queued, and `holds` read the owner file without the file lock, so it
  could miss a lock mid-acquire.
- Fix: the guard also runs on every poll (`_turn`), which removes the ticket
  and exits 4. `wait` stops on any exit other than "keep waiting". `holds`
  now runs under the app lock's file lock. `acquire` creates the lock folder
  and writes its owner in one locked step (`_take`).
- Lows: an error from `app-lock.sh holds` now aborts with exit 5 instead of
  failing open. Ticket lookups handle owners that contain spaces. AGENTS.md
  and app-lock.sh say to use the same thread ID for both scripts, and not to
  hold the app lock while a child waits for a slot. The CI concurrency group
  now includes the event name (`ci-<event>-<PR or sha>`).

## Verification
These cases ran on Linux with temporary lock and queue folders:
- A lock holder's `wait` exits 4 and adds no ticket.
- After releasing the lock, `wait` gets a slot.
- A running job takes the lock and then refreshes its ticket: exit 0.
- Another owner still waits in the queue as before.
- A lock holder whose running ticket is more than 3 hours old is refused, with
  exit 4. A review found this case.
- Round 2 and 3 (Linux, temporary folders, `.amp/in/orb-backup/test-lock-order.sh`
  in the release owner's orb): all of the above pass. An owner that takes
  the lock while queued is refused on its next poll, and its ticket is
  removed. `holds` returns 1 or 0 as expected. A broken app-lock.sh gives
  exit 5. A spaced owner's ticket is cleared by `done`.
- Neon round 2: 95, with no High or Medium. All round-1 findings are closed.
  Its one new Low is fixed: when `acquire` can't take the lock, it now
  reports the error from `_take` instead of running a bare `mkdir`, which
  could leave a lock with no owner. Checked with an unreadable flock file:
  exit 1, the error is printed, and no lock folder is left.
