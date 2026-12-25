# Browser cleanup after a call moves, 25 December 2026

Blurt ecef883 prompted a check of VoiceiQ’s own cleanup. At `d812abf4` the Mac mini simulated three failed switch-offs for PID 101 and a new pulse for 202. Both Stop and launch cleanup saw only 202. The regression failed twice without touching a browser or the user’s settings.

Keep the immediate release attempts and Meet hold intervals. Track subsequent retries separately for each browser and update the saved PIDs under a lock so finishing one cannot erase another. The sampler still yields after three retry ticks. This implementation uses VoiceiQ’s own sampler and read-back logic, with no Blurt code copied.
