# Fix typed text waits for web fields

On 2026-12-15, cyron chose "Wait for web field support" over shipping the native-only version of Fix typed text.

#415 went through these rounds:
- Neon pass 1 scored 48.
- Pass 2 scored 82. The Mediums were paragraph loss in Chrome contenteditable fields and a false failure after focus loss.
- The native-only cut-back (4e9986a7) passed every Mac check: CI, 31 targeted tests, 771 Core tests, behavioural red controls, and the signed TextEdit, Chrome-refusal and shortcut checks. Its Neon gate was held for the decision, and it never ran.

#415 is closed with its branch kept. Web field support is tracked in #416 and starts from that branch. This matches the Neutral voice decision (#411, #413): cyron prefers the fuller version over a narrowed one.

The Hex Labs order is now:
1. stop phrase;
2. speakers-only mute;
3. the fuller Neutral voice (#413);
4. Fix typed text with web fields (#416).
