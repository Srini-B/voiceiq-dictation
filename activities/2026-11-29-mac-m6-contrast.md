# 2026-11-29 — Mac contrast polish (M6)

The release review of main at 9abce7f4 scored the Mac 84 on contrast. Its four
findings, checked against main after #178:

1. **Light-mode secondary grey.** SwiftUI `.secondary`, `Color.secondary` and
   `NSColor.secondaryLabelColor` draw #808080 on white, 3.9:1. Every use in
   `App/Sources` and in the shared Settings sections in VoiceIQCore (on-device
   models, Speech, Granola import) is now `VQ.Colors.muted`, and form footers
   and toggle subtitles set muted explicitly. On a selected History row the
   chips follow the row's primary text, as its meta does. The one `.secondary` left in
   `App/Sources` is the row ⋯ menu (`RowMoreMenu`), on purpose: it doesn't know
   the selection, and `.secondary` reads on the blue selection (4.2:1) and as a
   glyph on white (3.95:1, above the 3:1 for graphics).
   Muted's light value moved from #6E727C to #686C76: the old value read
   4.45:1 on the grouped page and 4.19:1 on a Settings card; the new one reads
   4.86:1 and 4.57:1 (5.26:1 on white). This also applies on the iPhone.
2. **White on the dark accent.** The Cost provider picker was already the token
   `SegmentSwitch` after #178. The two `.borderedProminent` buttons left with
   the default tint (transcript edit "Save", "Update notes") are tinted
   `primaryFill`, where white reads 7:1 instead of 2.8:1.
3. **Unplayed waveform bars.** Already fixed by #178 (4.8:1 light, 4.2:1 dark).
4. **Pill edge over a dark window** (1.18:1, no stroke). Every pill surface
   (capsule, tinted chip, success badge, and the macOS 14–15 fallbacks, which
   had an 8% rim) gets a 1-point white rim at 22%: about 2.1:1 against a dark
   window.

Verification: CI builds, and light and dark captures on the Mac mini.
