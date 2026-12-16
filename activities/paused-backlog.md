# Backlog while development is paused

Development has been paused since 0.24.0 (111), at cyron's request on 2026-12-16. Items collect here and wait until he says to start again. Nobody acts on them during the pause.

## Needs cyron's devices

- Three real dictations with Neutral voice on. A paid writer is needed to see a rewrite.
- Hardware mic mute in meetings.
- Real headphones with "Only on speakers".
- Settings sync from Mac to iPhone.
- Live and Standard on his saved settings, now that Standard is the default.
- The MacBook's mic key (#408), which hasn't been pressed on real hardware.

## Known issues (in the 0.23.0 notes)

- A quote or comma right before the stop phrase may be removed.
- When the pointer leaves the pill and comes straight back, its controls sometimes don't reopen.

## Parked work

- #430, the writer rule for nonsense words. It's closed, and the branch is kept at 95a54e62.
  - Neon scored it 78.
  - In the smoke check, the writer invented "AirChrome" and changed Karan → Kiran and Vanya → Vaanya.
  - It needs a new approach.
- #423, quote trimming. It's closed, and the branch is kept at bc5b6e35.
  - Try the simpler rule first: never touch the body's punctuation.
- The release path:
  - GitHub's xcode-27 runners stalled from 15 Dec, so 0.23.0 and 0.24.0 were built on the Mac mini.
  - The Mac mini's App Store Connect key once failed upload-record creation with "credentials missing or invalid". The next try worked.
  - Apple's beta review submission limit allows one waiting review at a time.

## Upstream watch

The Hex and FluidVoice watch keeps its findings in its own [backlog](https://ampcode.com/artifacts/upstream-watch-backlog-c94ec6b5-f58f-4c59-9474-6f4d2e648138), not in this file.

## Deferred Neon reviews

The deferred reviews run on 20 Dec. Their High and Medium findings are added below.
