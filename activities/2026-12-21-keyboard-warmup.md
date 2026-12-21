# 21 December 2026: cancelled keyboard warmups

Neon's group 3 review (82/100) found one Medium in #441. A timer can
finish before the main actor resumes the keyboard. If dismissal or a memory
warning cancels the task in between, the successful wait doesn't throw.

On the Mac mini's iOS 27 simulator, `KeyboardLaunchTests` at `66a9209a`
interrupted the first successful wait with dismissal. The keyboard still
requested the lexicon and checked the model once each. A warning at the
second wake also allowed one model check. Both tests failed (exit 65).

Both steps now check cancellation and the controller's active warmup before
starting work. Reappearance cancels the previous task before replacing it,
so the old task cannot use the new one's slot. The replacement test checks
that the new appearance still warms spelling and checks the model once.
This does not establish what caused the original phone fallback.
