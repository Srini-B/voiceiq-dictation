# Keyboard: live waveform between Cancel and Stop (2026-11-29)

## Why

cyron sent a screenshot of the iPhone keyboard while dictating: the
suggestion row showed only a white ✕ and a red ■ side by side in its middle,
with no waveform and only a faint streak behind them. The keyboard code is
the same on main (after the Mac and iPhone redesign, #151–#158) and on
release-0.8.0; the redesign did not touch the keyboard. The strip
(2026-11-07) put Cancel, the elapsed time and Stop in one row, with a faint
red glow (`LevelGlow`) behind them as its only waveform. Only the time held
the row open; it shows only while the snapshot carries
`recordingStartedAt`, and without it the strip shrank to the two buttons.
Why the start time was missing in that dictation is not yet known; the new
strip keeps its layout either way.

cyron's rules for the keyboard: during dictation VoiceiQ's own waveform
replaces the suggestion row, the shortcuts sit at the row's ends, the
keyboard gets no taller, no Hex logo, and no dictation starts from inside
the keyboard. Design reference: Voicenotes' keyboard on Refero (✕ at the
left end, the waveform across the middle, the confirm button at the right
end).

## What changed

- `RecordingStrip`: Cancel at the left end and a red Stop at the right end,
  where the row's shortcuts sit otherwise. Between them `LevelWave` takes all
  the room, followed by the elapsed time. The grey capsule behind the strip
  is gone.
- `LevelWave` replaces `LevelGlow`. Following cyron's follow-up ("keep the
  same waveform design from meeting section, but just one sided on ios and
  macOS when dictation"), it is the meeting waveform drawn one-sided:
  `OneSidedLiveWaveform` (VoiceIQCore/Sources/DesignSystem/VQWaveform.swift),
  shared with the Mac pill. 3 pt bars on a 5 pt pitch (`VQWave`, which the
  meeting waveform now reads too) in `VQ.Colors.accent` rise from a faint
  baseline, newest at the right beside the red dot for now, older ones
  scrolling left. Same data (`SharedStore.levelBars`), the same 0.06 s timer
  and plain shapes, which is what draws on a device.
- The elapsed time counts on its own timer instead of `Text(timerInterval:)`.
- Review follow-ups (Fable 5.2): the bars get the strip's height less the
  dot's room (no vertical padding; 25 pt on an iPhone in portrait); the
  shared view keeps left-to-right order in every language, owns Reduce
  Motion and hides itself from VoiceOver; its line stops where the bars do,
  as the meeting waveform's; Cancel has the key edge shadow of the shortcut
  it replaces. The keyboard's own accent (Dictate pill, Hex's return key)
  stays as it was: moving it to `VQ.Colors.accent` risked losing its dark
  value where Hex resolves the UIColor, and white on the lighter dark blue
  falls to 2.8:1. Dark mode keeps two close blues (#5786F0 keys, #7098F5
  waveform) until that is done with a UIKit token and `onAccent`.

## Release

Not in 0.8.0. The fix needs the VQ tokens, which arrived with the redesign
and are not on release-0.8.0, and 0.8.0 is frozen at its gated head. It
ships with 0.9.0.

## Verification

See the PR for the Simulator run on the lobsters-mac-mini runner (before on
main, after on the branch, light and dark, and a dictation video), the
KeyboardTests run and the Fable 5.2 review.
