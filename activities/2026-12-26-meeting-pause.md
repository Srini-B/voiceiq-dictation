# 26 December 2026: Pause meeting recordings

Keep one meeting open across breaks on Mac and iPhone. Muting alone would
retain the call and leave time in the transcript, so both input queues use
one host clock before conversion. The normal Stop path still owns processing.

`MeetingCaptureTests.testRepeatedPausesKeepBothFilesOnActiveTimeAndExcludeQueuedSpeech`
reads back two synthetic CAF files after two resumes and a paused finish.
It checks for leaked samples, alignment after a short first track, and 0.75 s
of active audio. On the Mac mini the test passed with 12,000 frames per
track and failed without the pause guard: marker 999 leaked at frames 4,000
and 3,000, leaving 20,000 and 19,000 frames. The signed Mac test kept the
local mute across three pauses and two resumes. Stop while paused saved
4.56 seconds from about 33 seconds of wall time. No stored format change.

The first Neon pass (76) and Mac check caught the collapsed pill ring over
Paused. Use the padded status layout, validate host timestamps, reset the
device gap clock before conversion, and bind Live Activity actions to the
displayed recording revision. Reject speaker observations spanning a break.
An iPhone write error stops recording for Retry, counting only written frames.

Neon re-reviewed those fixes at 97. The signed recheck showed 0:02 before
and after Resume, and mic and system lengths within 7 ms. The iOS 27
simulator exercised Notes and Home. A paused 0:04 saved 3.9915 s (0:03),
so the iPhone paused display now uses committed frames and the player’s
rounding. No hardware iPhone, Live Activity or real pointer hover test.

The 0.28.0 release review found two edge cases. On the release candidate,
five assertions failed in two new Mac tests: eight seconds of simulated
mic setup produced 136,000 instead of 8,000 padding frames, and both taps
accepted another buffer after ENOSPC. Start the shared clock once at mic
capture and check the shared write failure before accepting or appending
audio, including after device-gap padding. Neither change affects dictation.

Both regressions passed on the mini with the fix (14 capture tests, both
app builds green). Neon scored 94 and confirmed both fixes. Keep standalone
speaker sampling on its own running clock and count from Resume if capture
starts during a pause, even though the current UI only pauses after startup.

The second release review found that screen-read speaker names used wall
time to reconstruct host timestamps. The Mac mini reproduced the drift
without changing the machine clock: advancing synthetic audio time across
a 12-second pause gave offsets near zero instead of 2 and 8 seconds. Use
host time throughout sampling, including browser reads and speaking bursts.
This affects name matching only, not the audio or saved duration.
