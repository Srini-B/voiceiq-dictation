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
