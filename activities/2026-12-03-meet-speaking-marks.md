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
- `score.py` first took its offset from the page's first load and scored two right names as wrong. It now aligns on the reload's first turn. With the true offsets, every share was 1.0.

**Known gaps:**
- An Accessibility tool that holds the page tree open (VoiceOver, an inspector) turns the speaking reader off.
- A diarized label holding only a short split-off turn can stay unnamed.

**Rollback:** revert the PR. Samples without `speaking` are read as before.
