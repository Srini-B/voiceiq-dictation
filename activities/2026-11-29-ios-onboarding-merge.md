# 2026-11-29: iPhone onboarding, intro merged into setup (0.9.0)

Why: cyron's review of the onboarding from PR #176. The three intro slides
repeated what the setup pages said; their titles wrapped to two lines; the
keyboard drawing showed a generic waveform and red stop key that VoiceiQ's
keyboard doesn't have; Open VoiceiQ Settings often opened Settings' home
page; the switch page's practice field went unnoticed, so the globe key was
never on screen; and the Try it page added nothing.

What changed:

- Four pages instead of three slides and five setup pages: the microphone
  ("Talk. VoiceiQ types.", with VoiceiQ's keyboard dictating a reply), the
  model key, adding the keyboard, and switching to it. `IntroSlides.swift`
  is gone. The saved page moved to a new key (`mobileOnboardingPage`) so a
  half-finished six-page onboarding doesn't resume on the wrong page.
- Titles stay on one line, shrinking to fit below the accessibility sizes.
- `VoiceIQKeyboardDrawing` copies the real keyboard: the suggestion row's
  cursor control, Paste last and blue Dictate pill with `TalkMark`
  (from PR #178), the letter keys, and while recording, Cancel, the timer
  and Stop in one capsule over the red level glow.
- `openAppSettings()` opens `settings-navigation://com.apple.Settings.Apps/<bundle ID>`,
  a private Settings address (fine for TestFlight), and falls back to the
  public URL.
- The switch page focuses its field as it opens, so the keyboard and its
  globe key are up; the footer stays above the keyboard and becomes Start
  using VoiceiQ once the keyboard reports Full Access. It is the last page
  and doesn't move on by itself.
- App Review rejected a build under 5.1.1(iv): a custom screen before the
  permission prompt had an "Allow" button. Every button before a system
  prompt now says Continue: iPhone onboarding's microphone page, Settings ›
  Keyboard & Permissions, and the Mac first-run permission rows (microphone,
  Accessibility, Screen Recording). A denied microphone shows a short notice
  and Open Settings (Mac: the row's button becomes Open Settings).
- Design reference: Voicenotes' first-time setup on Refero (flow 14245),
  whose switch step shows a picture of its keyboard above the open system
  keyboard.

Verification:

- VoiceIQiOS builds unsigned for the iPhone 18 Pro Simulator (iOS 27) on the
  Mac mini. The first build hit a Swift type-checker crash ("failed to produce
  diagnostic") from a method reference in a ternary with nil; a typed
  `backAction` property fixed it.
- Fable 5.2 review, first round 80/100. Fixed: the last page didn't fit above
  the keyboard (title, field and status now come first, the drawing is
  shorter); VoiceOver announcement on the last page; the focus task now
  respects cancellation; the drawing's emoji key, glow direction and feather,
  dark-mode blue and key metrics; the Settings link from the keyboard uses the
  same deep link; dead code (TalkKeyGlyph's recording look, Wordmark).
- Simulator screenshots and video: in the PR.
