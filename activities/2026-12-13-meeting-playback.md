# 2026-12-13: Meeting fixes from the 0.14.0 review

Neon scored #347–#351 at 78. The Medium in #349 blocked 0.16.0 because a cancelled track read could disable Play in Assign speakers. The view now hands publication to `PlaybackTracks.load`, which checks cancellation on the main actor after the detached read. The read itself can finish.

The two Lows affected short turns and voice lookup. Playback now counts partial 100 ms windows and skips empty turns. Known voices uses the folders that `MeetingStore` already found while reading metadata, in the same order and with the current meeting excluded.

On the Mac mini, all three tests failed as expected at `11831df0`. The cancelled read left no playable mic URL, the 1.02–1.08 second turn chose the mic instead of the system track, and two earlier meetings plus one excluded meeting took three directory listings instead of one.
