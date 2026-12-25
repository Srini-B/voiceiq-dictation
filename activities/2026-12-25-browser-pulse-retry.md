# Browser cleanup after a call moves, 25 December 2026

Blurt ecef883 prompted a check of VoiceiQ’s own cleanup. At `d812abf4` the Mac mini simulated three failed switch-offs for PID 101 and a new pulse for 202. Both Stop and launch cleanup saw only 202. The regression failed twice without touching a browser or the user’s settings.

Keep the immediate release attempts and Meet hold intervals. Track subsequent retries separately for each browser and update the saved PIDs under a lock so finishing one cannot erase another. The sampler still yields after three retry ticks. This implementation uses VoiceiQ’s own sampler and read-back logic, with no Blurt code copied.

PR #462 scored 82 and 84 in its two Neon passes. The second pass found that Stop could leave detached cleanup running and that a missing call window could prevent retries. The follow-up uses a child task that inherits cancellation and gates only sampling on finding the call. Before downgrading, stop the meeting and let cleanup finish: older builds understand one saved PID, not several.
