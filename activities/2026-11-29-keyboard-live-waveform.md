# Keyboard: live waveform between Cancel and Stop (2026-11-29)

## Why

cyron sent a screenshot of the iPhone keyboard while dictating: the
suggestion row showed only a white ✕ and a red ■ side by side in its middle,
with no waveform and only a faint streak behind them. The keyboard code is
the same on main (after the Mac and iPhone redesign, #151–#158) and on
release-0.8.0; the redesign did not touch the keyboard. The strip
(2026-11-07) put Cancel, the elapsed time and Stop in one row, with a faint
red glow (`LevelGlow`) behind them as its only waveform. When the time was
missing, nothing held the row open and the strip shrank to the two buttons.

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
- `LevelWave` replaces `LevelGlow`: the meeting waveform's bars (3 pt on a
  5 pt pitch) in `VQ.Colors.accent`, mirrored about the centre line, newest
  at the right, older ones scrolling left; slots with no level yet are faint
  dots. Same data (`SharedStore.levelBars`) and the same 0.06 s timer and
  plain `Shape`, which is what draws on a device.
- The elapsed time counts on its own timer instead of `Text(timerInterval:)`.
- The keyboard compiles the shared VQ tokens
  (`VoiceIQCore/Sources/DesignSystem`, project.yml) because it links only
  VoiceIQBridge. `KeyboardPalette.recording` is now `VQ.Colors.record`.

## Release

Not in 0.8.0. The fix needs the VQ tokens, which arrived with the redesign
and are not on release-0.8.0, and 0.8.0 is frozen at its gated head. It
ships with 0.9.0.

## Verification

See the PR for the Simulator run on the lobsters-mac-mini runner (before on
main, after on the branch, light and dark, and a dictation video), the
KeyboardTests run and the Fable 5.2 review.
