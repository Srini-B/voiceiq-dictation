# Keep one-word speaker labels, 23 December 2026

Drop the proposed smoothing rule. It added six correct labels across 43,167 timed words, but changed two far-side words that the reply check required it to leave alone. Both changes were corrections. Restricting the rule to non-overlapping words changed nothing, so that version failed the accuracy requirement.

## Twelve AMI tracks

The counts below include VoiceiQ's existing step that folds stray voices into nearby speakers. A correction changes a wrong label to the reference speaker. A regression changes a correct label to a wrong one. The last column counts changes between two wrong labels.

| Track | Words | Correct before | Correct after | Moved | Corrections | Regressions | Still wrong |
|---|---:|---:|---:|---:|---:|---:|---:|
| ES2004a far | 1,547 | 1,339 | 1,339 | 0 | 0 | 0 | 0 |
| ES2004a room | 2,614 | 2,209 | 2,209 | 0 | 0 | 0 | 0 |
| ES2004b far | 4,704 | 4,346 | 4,346 | 0 | 0 | 0 | 0 |
| ES2004b room | 6,763 | 5,985 | 5,985 | 5 | 2 | 2 | 1 |
| ES2004c far | 4,673 | 4,205 | 4,206 | 1 | 1 | 0 | 0 |
| ES2004c room | 6,968 | 6,166 | 6,167 | 1 | 1 | 0 | 0 |
| ES2004d far | 3,943 | 3,307 | 3,308 | 1 | 1 | 0 | 0 |
| ES2004d room | 6,134 | 4,917 | 4,920 | 4 | 3 | 0 | 1 |
| IS1009a far | 798 | 583 | 583 | 0 | 0 | 0 | 0 |
| IS1009a room | 1,986 | 1,637 | 1,637 | 0 | 0 | 0 | 0 |
| TS3003a far | 519 | 345 | 345 | 0 | 0 | 0 | 0 |
| TS3003a room | 2,518 | 2,254 | 2,254 | 0 | 0 | 0 | 0 |
| All | 43,167 | 37,293 | 37,299 | 12 | 8 | 2 | 2 |

Word accuracy rose from 86.3924% to 86.4063%. Both regressions were on ES2004b room: “Um,” at 1,372.06 s and “Right,” at 1,665.69 s. All 12 changes involved overlapping speech. Before folding stray voices, the same 12 changes took the correct count from 37,273 to 37,279.

Voice matches stayed the same because the rule changes word labels after clustering. At distance 0.30 and margin 0.10, `voices.py` counted 86 correct, 0 wrong and 4 missed with combined enrollment. Separate enrollment gave 34/0/8 for far and 42/0/0 for room.

## Two far-side words changed during overlapping speech

The Mac mini no longer had the [22 October replay](2026-10-27-meeting-owner-and-update-notes.md) in the local stores checked. We used the AMI fallback. On each far track, we counted every interior word whose reference speaker differed from both neighbours in time order, without filtering on text, punctuation or gap. Of 1,127 such words, 923 had the same speaker on either side. The only two changes belonged to that group:

| Track | Start | Word | Before | After and reference |
|---|---:|---|---|---|
| ES2004c far | 367.57 s | yet? | Project Manager | Marketing Expert |
| ES2004d far | 333.33 s | also. | Industrial Designer | User Interface Designer |

These were parts of “Not yet?” and “here also.” Another speaker interrupted each phrase in the time-ordered words. The reference test counts both even though neither was a standalone reply. None of the 137 non-overlapping one-word turns changed. This does not establish that the October replies would be safe.

## How to repeat the comparison

The idea came from a behaviour description of FluidVoice 179197c3. We did not inspect or use its code. A temporary Swift probe on `f2db6e9f` used the [same audio and model as #456](2026-12-21-ami-warm-start.md), with FluidAudio 0.18.8 at 0.1. The input and reference hashes matched. No private calls or transcription service were used.

1. Read timed words from AMI manual annotations 1.6.2 as in `prepare.ami`. Attach punctuation to the preceding word of that speaker before sorting by start, end and agent. Exclude the owner on far tracks. Use all four speakers on room tracks. The two mixes share words, so these are 12 track observations of six meetings.
2. Number `DiarizeProbe` slots by first appearance. Raw and app speaker counts agreed on every track. Fix one mapping per track with `score.mapping` by time overlap. Use the same mapping for both passes. Reference timings isolate attribution from speech recognition errors.
3. Run `FarSideSpeakers.label` and `settled`. In one pass over the original settled labels, change the middle of A–B–A to A if the previous word does not end a sentence (`SpeakerLinker.endsSentence`) and both gaps from end to next start are below 0.35 s. Negative gaps count as overlaps. Allow a sentence ending on the middle word. Do not cross tracks or change either endpoint.
4. Run `MeetingTranscriber.foldingStrayVoices` on both results. Check the renumbered baseline against `MeetingTranscriber.split`. Score before renumbering so a change in display order cannot count as a speaker change. Count each timed word once per track. For the non-overlap check, require both gaps to be nonnegative as well.
