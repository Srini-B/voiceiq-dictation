# No work window; Neon is the only reviewer

**When:** 2026-12-02, decided by cyron and relayed by the Space. In force at once.

**What changed:**
- **Work window removed.** Agents work at any hour, every day, weekends included. The earlier windows existed only because of Fable's quota: Sunday to Thursday nights from 2026-11-30, then a Wednesday and Friday nights proposal on 2026-12-02 that never merged. cyron: "Cancel the weekly work schedule… Work on it 24/7."
- **Releases:** whenever something worth shipping has passed its gates. The limit of two a day set here was removed on 2026-12-15 (activities/2026-12-15-release-0.21.0.md).
- **Fable retired.** cyron: "No more fable. Only agy when available."
  - No thread uses Claude Fable for reviews, scoring or helpers.
  - Gemini 4 Neon through the unmodified agy CLI on BlueLobster does every review and blind score, within the AGENTS.md limits.
  - The merge and release gate is Neon 90+ with no open High or Medium.
  - When agy is unavailable, the review waits; there is no fallback.
- **Development:** stays on Claude Opus 5.5.

**Where recorded:**
- AGENTS.md (Model use, agy, Releases).
- The release owner's schedule, now cancelled.
- Every worker was told.
