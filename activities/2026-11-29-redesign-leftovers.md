# 2026-11-29 — Redesign leftovers

Closes the items the November redesign (#151–#158, #177) left open.

- **Waveform.** Unplayed bars, and the dot for a muted mic, are muted
  (#6E727C) in light and #7A7E88 in dark instead of `faint`. Faint read at
  2.4:1 (light) and 2.8:1 (dark) on the player; these read 4.8:1 and 4.2:1,
  above the 3:1 that graphics need. Played bars on both sides are ink, so the
  playhead step stays at 3.8:1 (light) and 3.7:1 (dark).
- **Shared shadow.** `VQ.Shadow` and `vqFloatingShadow()` replace the
  shadows written out by hand on the player, the iPhone dock and Talk key,
  the iPhone banner, the keyboard guide's menu, and the Mac export toast.
- **Record reds.** `VQ.Colors.recordFill` (#C4343A) is the Stop fill under
  white text, on the Mac sidebar and the iPhone recorder. `recordText`
  (#B3282E light) tints "Unmute my mic", where record red on its own wash
  read near 3:1. `VoiceIQUI.Colors.errorFill` points at `recordFill`.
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
    Folders and Delete (with a confirmation alert). The index is read off the
    main thread; titles match until it arrives. Stop stays in reach while a
    note records during a search.
  - The segment switch has a VoiceOver label and a hairline ring on the
    track, which nearly matched the grouped page.
- The merged `redesign-all` branch was deleted from the remote; the
  `redesign-*` branches were already gone.
- **Talk mark (cyron's feedback).** The Talk key on Home and Notes, and the
  drawn Talk key in the keyboard guides and intro slides, show the keyboard
  Dictate button's mark (a short waveform in front of the VoiceiQ face)
  instead of the plain SF waveform. `TalkMark` in the app's asset catalogue
  is made from `BrandMark` with the same ImageMagick steps as the keyboard's
  `DictateMark` (brightness to alpha, trim), at 28 pt. The Mac shows no plain
  blue waveform mark outside the pill, which another change owns.
- **One keyboard blue (#180's leftover).** The keyboard's accent (Dictate
  pill, active row buttons, Hex's return key, slide-to-type trail, accent
  picker) is `VQ.Colors.accent`, so dark mode has one blue (#7098F5) instead
  of #5786F0 for keys beside #7098F5 for the waveform. #180 held this back
  because a SwiftUI colour turned into a `UIColor` could lose its dark value
  where Hex resolves it, and white on the lighter blue reads 2.8:1. Both are
  handled: `VQ.Colors.accentUIColor` and `onAccentUIColor` are UIKit dynamic
  colours that `VQ.Colors.accent` and `onAccent` are built from, and what
  sits on the blue uses `onAccent` (6.5:1 in dark, up from white on #5786F0
  at 3.5:1). The Hex return key and accent picker take it from
  `FullKeyboardPalette.actionInk` (patch 0012); themes keep white. A clean
  `scripts/sync-hex-keyboard.sh` at the recorded upstream commit reproduces
  the tree.
- **Review round 2 (Fable 5.2, 92/100).** Lows fixed before merge: the
  keyboard's Done pill fills `recordFill` (a white glyph on record red read
  3:1 in dark); the iPhone switch track pads 3 pt so the selected ring clears
  the track ring; Cost lists five or more providers in a menu; the Delete
  alert leaves out audio for an import. The Talk key's record red while
  recording is left as the spec has it.
