# 2026-11-29 — Mac alert accent in dark

The #196 review left one Low: system-drawn controls take the Mac AccentColor
asset, whose dark value was #7098F5 (the `accent` token). An alert's default
button, such as Rename Meeting, draws white on it: 2.8:1.

- The asset's dark value is now #3A6FD8. White reads 4.72:1 on it, and as a
  control fill it reads 3.53:1 against a #1E1E1E window (3:1 is needed for
  non-text). Light stays #2252BC. The iPhone has its own asset and is
  unchanged.
- No single blue can carry both white text (4.5:1) and text on a dark page
  (4.5:1), so link text no longer relies on the asset: the four `Link`s and
  the speaker picker's "Reset" set `VQ.Colors.accent` (#7098F5 in dark, 6:1).
- `VQ.Colors.accent` and the token-drawn controls (SegmentSwitch, the
  Meetings Record button, selection fills) don't read the asset and are
  unchanged.

The release owner pulled this into 0.8.0 if it merged by 14:30 UTC.
Verification: CI, and dark captures on the Mac mini of the alert, a
switch, a link and the selected segment, before and after.
