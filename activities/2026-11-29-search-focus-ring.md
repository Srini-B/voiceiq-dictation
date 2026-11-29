# 2026-11-29 — Mac search field focus ring

The M6 pass 2 review on 1d555724 found that the History and Dictionary search
fields showed no focus: Tab focused them and the caret showed, but the capsule
kept its grey fill. Each is a `.plain` TextField in a custom capsule, which
suppresses AppKit's ring.

Both fields now share `searchCapsule(focused:)` (Components.swift), which draws
the capsule and, while a `@FocusState` says the field has focus, a 2-point ring
in the `accent` token: 6.2:1 against `fill` in light, 5.6:1 in dark. It uses
the token, not the AccentColor asset that #199 darkened for alert buttons. As the system
ring, it shows only in the key window, and it fades in over 0.12 s. The
meeting chat composer's focus stroke is 2 points to match. The Dictionary's
add-row fields ("Write it as", "Heard as") still show only a caret; that is
a follow-up.

The release owner asked for it in 0.8.0. Verification: CI, and light and dark
Mac captures of both fields focused.
