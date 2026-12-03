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

## Verification
These cases ran on Linux with temporary lock and queue folders:
- A lock holder's `wait` exits 4 and adds no ticket.
- After releasing the lock, `wait` gets a slot.
- A running job takes the lock and then refreshes its ticket: exit 0.
- Another owner still waits in the queue as before.
- A lock holder whose running ticket is more than 3 hours old is refused, with
  exit 4. A review found this case.
