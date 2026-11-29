# Keyboard waveform: polished to match the meeting waveform (2026-11-29)

## Why

After #180 cyron compared the keyboard's recording strip with the in-app
meeting waveform: "Somehow the waveform on the above is not looking elegant
as on inside the app." His video showed most bars standing at full height,
a picket fence with a few dips, and the red now-dot hanging below the line
next to the time. He then asked: "Remove the red dot next to waveform when
recording on all places."

## Cause

Both waveforms use the same bars (3 pt on a 5 pt pitch, `VQWave`), colour
and line. They differ in what they're fed:

- The meeting waveform maps each 100 ms buffer's RMS from −60 dBFS (a nub)
  to −15 dBFS (full), unsmoothed, so steady speech stands at about two
  thirds and every pause between words dips.
- The keyboard and the Mac dictation pill drew the mic level
  (`AudioLevelCurve`), a compressive curve that lifts quiet speech to
  mid-range and saturates near −21 dBFS. On top of that, `LevelBars`
  smoothed it with a fast attack and a slow release, which held the bars up
  between words. Ordinary speech filled the row.

## What changed

- `LiveDictationWaveform` (was `OneSidedLiveWaveform`) turns each level back into its RMS
  (`AudioLevelCurve.rms(fromLevel:)`) and draws it on the meeting scale
  (`VQWave.height(rms:)`). The Mac pill uses the same view, so it changes
  the same way and the two still match. `AudioLevelCurve.swift` is compiled
  into the keyboard and KeyboardTests targets, as the DesignSystem folder
  already is.
- `LevelBars` keeps each 100 ms level as is.
- No red now-dot. Centred on the line, half of it hung below the row's
  content; cyron then asked to remove the dot next to every recording
  waveform. The bars now run to the waveform's right edge. The Mac pill and
  meeting player PR removes it from the live meeting waveform.
- The bars' right edge snaps to whole points.
- Centred, both ways, no line. Shown the collapsed Mac pill with bars on a
  baseline, cyron asked: "no underline, make it center vertically so that
  it goes both ways based on meeting/dictation". Each bar now grows both
  ways from the middle, as the meeting waveform draws your side when there
  is no call side, and there is no line. That replaces the one-sided
  design of #180, so the view is renamed `LiveDictationWaveform`.
- Silence is a faint nub in the middle. An accent nub standing above a
  baseline drew a quiet room as a row of dots (cyron on the Mac pill:
  "Ugly"); with no line at all, a silent pill would be empty. A window
  under a fifth of the height (about −51 dBFS, `VQWave.silence`) is drawn
  as a 3 pt nub in `VQ.Colors.faint`; louder windows are accent bars at
  least a fifth of the height.
- A slot with no level yet draws as silence, so the waveform spans its
  width from the first frame instead of growing in from the right.
- Under Reduce Motion, where every bar stands at the latest level, the
  keyboard takes a new level at most twice a second, as the Mac pill does.
  The recording strip keeps Cancel left and Stop right in right-to-left
  languages.
- Keyboard: 5 pt above and below the waveform in the row (4 pt in
  landscape), the shared levels checked 30 times a second instead of every
  0.06 s so the bars step left evenly every 100 ms, and the time in medium
  weight instead of semibold.

Not changed: the dark-mode blue between the keys (#5786F0) and the waveform
(#7098F5). PR #178 (redesign leftovers) unifies it on `VQ.Colors.accent`.

## Every single-track waveform centred (round 4)

cyron, on the Mac History dictation player that #182 had drawn one-sided
on a bottom baseline: "Waveform needs to be centred vertically with no
underline, I've told this before. A line when top and bottom bars appear
is fine." One-sided means one track, not bars on a line. `WaveBars` loses
its `oneSided` mode: a track with no call side (a dictation's playback, an
iPhone meeting live or played back) draws your side both ways from the
middle, and the centre line is drawn only when there is a call side to
divide from yours. The iPhone's live meeting card, which hears the room on
one track, draws `LiveDictationWaveform` (faint silence nubs across the
width from the start, no now-dot). The dictation player, the keyboard strip and the Mac
dictation pill now all draw one track the same way.

## Calmer idle (follow-up, PR #197)

#179's owner called the idle pill, a row of 3 pt nubs, its weakest state.
Silence is now a 2 pt dot (`VQWave.idleDot`) in the faint colour (80%
opacity read nearly empty in the dark pill: 2.32:1 peak, Fable 5.2),
and the dot row fades out over the outer fifth at the old end and to 35% at
the newest end (a pause right after speech must still show the waveform
listening), so an idle
waveform reads as a soft centred row, not a dotted rule. Speech bars are not
faded. The player draws a one-track silent bar as the same 2 pt dot, in its
played or unplayed colour. The slot row is centred in its frame, the dots
sit on whole points and the bars are exactly centred.

Verification (PR #197, Fable 5.2: idle 91, meeting card 91, the AXe "nan"
reasoning 92): Mac mini Simulator builds and KeyboardTests 43/0 on
08475543; stand-in pill renders (PillView can't render offscreen) and
real keyboard, player and silent card captures. Idle pill peak dot 2.93:1
on dark, the same as main's nub; the 5 dots of a pause after speech read
2.85 to 1.45:1. Open: the keyboard's fade mask and VoiceOver on a real
iPhone, the Mac slider in Accessibility Inspector, and the real PillView.

The playback bar's "Playback position" reads "nan" in AXe on main and
here. That comes from AXe, not the app: UIKit's accessibility tree, which
VoiceOver reads, returns "0:00 of 0:10", "0:01 of 0:10" and "0:04 of
0:10" before Play, while playing and after a pause, and AXe reports any
adjustable slider's AXValue as a number (AXe issue 45). No change. Still
open: hearing VoiceOver on a real iPhone, and reading the Mac app's slider
with Accessibility Inspector.

## Loud speech (review round 3)

The first cut turned the mic level back into its RMS. The level saturates
near −21 dBFS (0.87 on the meeting scale), so every louder window drew the
same bar: on the Simulator's `say` phrase 34 of 45 keyboard bars were one
height, and Fable 5.2 scored the parity 86. The captures now report each
100 ms window's RMS (`AudioCapturing.onRMS`, renamed from `onLevel`, whose
listeners apply `AudioLevelCurve` themselves, so silence detection and the
noise floor see the same level as before). `DictationCoordinator`
publishes it as `micRMS`; the iPhone app stores `VQWave.height(rms:)` in
`LevelBars`, and the keyboard draws the heights as is. The Mac pill still
draws the level through `LiveDictationWaveform(levels:)` until #179 samples
`micRMS`. The Simulator microphone meters 100 ms windows, as a device does,
instead of 50 ms.

## Verification

See the PR for before and after Simulator captures from the lobsters-mac-mini
runner, the in-app meeting waveform for comparison, KeyboardTests and the
VoiceIQCore tests, and the Fable 5.2 review.
