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
- Design reference: Voicenotes' first-time setup on Refero (flow 14245),
  whose switch step shows a picture of its keyboard above the open system
  keyboard.

Verification: see the PR (Simulator pass on the Mac mini, Fable review).
