# Browser cleanup after a call moves, 25 December 2026

Blurt ecef883 prompted a check of VoiceiQ’s own cleanup. At `d812abf4` the Mac mini simulated three failed switch-offs for PID 101 and a new pulse for 202. Both Stop and launch cleanup saw only 202. The regression failed twice without touching a browser or the user’s settings.

Keep the immediate release attempts and Meet hold intervals. Track subsequent retries separately for each browser and update the saved PIDs under a lock so finishing one cannot erase another. The sampler still yields after three retry ticks. This implementation uses VoiceiQ’s own sampler and read-back logic, with no Blurt code copied.

PR #462 scored 82 and 84 in its two Neon passes. The second pass found that Stop could leave detached cleanup running and that a missing call window could prevent retries. The follow-up uses a child task that inherits cancellation and gates only sampling on finding the call. Before downgrading, stop the meeting and let cleanup finish: older builds understand one saved PID, not several.

The fresh review of #463 scored 94 and closed all four findings. Both new Stop cases failed on the Mac mini at `c46da86d`: the cancelled sampler claimed and saved a browser, and a release interrupted on its first call still made all three calls. Recheck cancellation when claiming a browser and before each release attempt. Stop’s separate cleanup still owns any pending browser.

The 0.26.3 review also asked for an atomic handoff. At `b132eac1` a claim from an uncancelled task after Stop still succeeded and persisted the PID. Stop now closes claims under the same lock it uses to collect pending PIDs. No Accessibility call runs under that lock. The sampler checks cancellation again before enabling the tree and returns if the retry sleep throws.

The 0.27.0 review found that an in-flight enable can land after Stop’s cleanup. At `25bf72d6` the synthetic Mac test failed to close a browser that would respond on the third attempt. Cancelled pulses now use the same independent three-attempt task as Stop so cancellation cannot shorten the 500 ms pauses. Active sampling still tries once per pulse and retries on later ticks.
