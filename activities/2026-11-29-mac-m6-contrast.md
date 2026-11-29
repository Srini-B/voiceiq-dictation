# 2026-11-29 — Mac contrast polish (M6)

The release review of main at 9abce7f4 scored the Mac 84 on contrast. Its four
findings, checked against main after #178:

1. **Light-mode secondary grey.** SwiftUI `.secondary`, `Color.secondary` and
   `NSColor.secondaryLabelColor` draw #808080 on white, 3.9:1. Every use in
   `App/Sources` is now `VQ.Colors.muted` (#6E727C, 4.8:1), and the Settings
   form footers and toggle subtitles set muted explicitly. Selected rows still
   switch to the system primary.
2. **White on the dark accent.** The Cost provider picker was already the token
   `SegmentSwitch` after #178. The two `.borderedProminent` buttons left with
   the default tint (transcript edit "Save", "Update notes") are tinted
   `primaryFill`, where white reads 7:1 instead of 2.8:1.
3. **Unplayed waveform bars.** Already fixed by #178 (4.8:1 light, 4.2:1 dark).
4. **Pill edge over a dark window** (1.18:1, no stroke). The macOS 26 pill gets
   a 1-point white rim at 22%.

Verification: CI builds, and light and dark captures on the Mac mini.
