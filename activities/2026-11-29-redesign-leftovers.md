# 2026-11-29 — Redesign leftovers

Closes the items the November redesign (#151–#158, #177) left open.

- **Waveform.** Unplayed bars, and the dot for a muted mic, use `muted`
  instead of `faint`. Faint read at 2.4:1 (light) and 2.8:1 (dark) on the
  player; muted reads at 4.8:1 and 5.5:1, above the 3:1 that graphics need.
- **Shared shadow.** `VQ.Shadow` and `vqFloatingShadow()` replace the
  shadows written out by hand on the player, the iPhone dock and Talk key,
  the iPhone banner, the keyboard guide's menu, and the Mac export toast.
- **Record fill.** `VQ.Colors.recordFill` (#C4343A) is the Stop button's
  fill under white text. The Mac Meetings sidebar's Stop and Mute buttons
  now read `VQ` tokens directly; `VoiceIQUI.Colors.errorFill` points at it.
- **Mac.**
  - Privacy: the "Audio" row puts its description under the label in muted
    meta, like the other "What leaves your Mac" rows. `LocalAudioPrivacyRow`
    takes the row layout from each app; the iPhone keeps `LabeledContent`.
  - The people line at the top of a meeting's notes is plain muted names, as
    on the iPhone. Speaker colours stay in the transcript.
  - Cost's provider picker is the token `SegmentSwitch`, like its period
    picker.
- **iPhone.**
  - A token `SegmentSwitch` replaces the system segmented control on the
    dictation page (Written / What you said) and on Cost. The system laid its
    own grey over the track colour, so the track never matched `fill`.
  - Notes has an always-shown search ("Search notes") over titles, folders,
    people and the notes text, and a ⋯ button on each row with Rename,
    Folders and Delete (with a confirmation).
- The merged `redesign-all` branch was deleted from the remote; the
  `redesign-*` branches were already gone.
