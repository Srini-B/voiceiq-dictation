# 26 December 2026: Pause meeting recordings

Keep one meeting open across breaks on Mac and iPhone. Muting alone would
retain the call and leave time in the transcript, so both input queues use
one host clock before conversion. The normal Stop path still owns processing.

`MeetingCaptureTests.testRepeatedPausesKeepBothFilesOnActiveTimeAndExcludeQueuedSpeech`
reads back two synthetic CAF files after two resumes and a paused finish.
It checks for leaked samples, alignment after a short first track, and 0.75 s
of active audio. Apple verification pending. No stored format change.
