# Speaker naming: Google Meet's speaking marks

**When:** 2026-12-03 (PR #239).

**Why:** A Meet gallery shows every name all the time, so names on screen say nothing about who is talking. Meet does animate the speaker's tile, so VoiceiQ now reads that from the page through Accessibility. It is the first provider in the speaker-naming plan; Zoom web, Teams web, the Zoom and Teams apps, Slack huddles, Webex and FaceTime follow.

**What changed:**
- `SpeakingTiles` finds Meet's tiles without class names and marks a tile as speaking when its look changes at least twice in a burst of reads. `ScreenNameSampler` holds Meet's page tree open and reads those marks every second. `ScreenSpeakerNames.match` names voices from the marks when a recording has any.
- A chat app open beside the call (Messages) no longer takes the sampler for the whole recording.
- eval/live-call/meetmock: a Meet-shaped page that plays three AMI ES2004a speakers, with `score.py` to check the names.

**Verification (Mac mini, signed build, test mode):**
- The first end-to-end run named nobody: 7 of some 45 speaking ticks showed a speaker. Even read gaps aliased with the mock's 300 ms cycle, and a Messages window had taken the sampler.
- After the fix at f407f886, two runs, one with Messages in front of the Meet window:
  - A speaker was marked on 84 % and 86 % of the speaking ticks.
  - Maya, Daniel and Lena were named right, and no name was wrong.
  - Diarization split off Lena's first turn as a fourth label, which stayed unnamed.
- `score.py` first took its offset from the page's first load and scored two right names as wrong. With the true offsets, every share was 1.0. It now picks the shift that best lines up sound on the far track with the truth's turns; on a synthetic recording with a stray first load and a chime it found the true 20.0 s offset.

**Neon's first review (58: 4 High, 7 Medium, 6 Low) and what changed:**
- A hover is 2 look changes, so speaking now needs 3. A tile missing from a read counts no change there.
- Held tile elements can belong to someone else after Meet reorders tiles: each read checks the tile's tag still shows its name, and finds the tiles again if not.
- Every tile element reads with a 0.1 s timeout and each read stops at 0.25 s. Reads over 0.6 s on 3 ticks in a row end the hold for the recording.
- A subtree over half the page is no tile, so a one-name page (a 1:1 call, a spotlight) is left to the snapshot. The owner's own tile is skipped.
- Marks count only with at least 10 marked samples. The owner's name, UI words and cut tags are no one's mark. Lift compares a name's share against its mark rate while other voices talk alone, so the most talkative voice is still named.
- The burst's sample is stamped at its middle and reuses the tile names, with no second walk of the tree. A failed snapshot no longer skips the tick.
- The hold is let go, with retried switch-offs, when the call moves to another app or browser process. Stop retries the switch-off 3 times.
- `isChat(host:)` matches the host or its subdomains only, and a Meet room needs an anchored meet.google.com address with a whole meeting code.
- Not measured, and needing a real Meet call: Chrome's cost of the held-open tree on a large call, and Meet's real tile layouts. The slow-read cut-off and the one-name rule bound both.

**Neon's second review (84: 2 Medium, 2 Low) and what changed:**
- Lift with marks now weighs a name against the samples where the voice is silent (the user's turns, silence, other voices). With one far-side voice the old baseline was empty, so a tile marked all the time named it. Fewer than 2 such samples give no name from marks.
- The tiles and the page's text come from one walk (`CallWindowText.meetPage`), not two back to back, and 3 slow walks in a row end the hold like slow reads.
- After a hold ends, the next pulse waits a full 5 ticks. Stop during a snapshot no longer logs a failure or reads Accessibility after it.
- Without Screen Recording (no window titles) a chat app in front keeps the pick over a call app behind it.

**Known gaps:**
- An Accessibility tool that holds the page tree open (VoiceOver, an inspector) turns the speaking reader off.
- A diarized label holding only a short split-off turn can stay unnamed.

**Rollback:** revert the PR. Samples without `speaking` are read as before.
