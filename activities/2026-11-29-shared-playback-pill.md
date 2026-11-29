# 2026-11-29 — One playback pill for every recording

**Why.** cyron asked for the meeting player (play, back 15, time, waveform to
seek, length, speed) everywhere the app plays audio, each drawing its own
recording. Dictations still had a Play/Stop icon on the Mac and a Play button
on iPhone, with no waveform, no seek and no speed.

**What.** `MeetingPlaybackBar` now plays dictations too. It reads a dictation's
`audio.caf` like a meeting's mic track and draws it one-sided, bars standing on
a baseline, per cyron's rule that dictation is one-sided and meetings
double-sided (you above the line, the call below). The Mac dictation page shows
the bar under its header, as the meeting page does; the iPhone dictation page
shows it in Recording, through the same `RecordingAudioControls` the note page
now uses. The dictation-only Play/Stop (`RecordingPlayer.toggle`) is gone.
Speed is shared with meetings.

**Not changed.** Assign Speakers' per-speaker "Play this line" buttons stay
small: they play a few seconds of one turn, not a recording.

**Verification.** See PR for the Mac and iPhone builds, package tests and
screenshots.
