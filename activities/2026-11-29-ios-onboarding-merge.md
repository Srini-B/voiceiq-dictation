# 2026-11-29: iPhone onboarding, intro merged into setup (0.8.0)

Why: cyron's review of the onboarding from PR #176. The three intro slides
repeated what the setup pages said; their titles wrapped to two lines; the
keyboard drawing showed a generic waveform and red stop key that VoiceiQ's
keyboard doesn't have; Open VoiceiQ Settings often opened Settings' home
page; the switch page's practice field went unnoticed, so the globe key was
never on screen; and the Try it page added nothing.

What changed:

- Four pages instead of three slides and five setup pages: the microphone
  ("Talk. VoiceiQ types.", with VoiceiQ's keyboard dictating a reply), the
  free on-device model, adding the keyboard, and switching to it.
  `IntroSlides.swift` is gone. No API key page (cyron, 2026-11-29): the key
  lives in Settings, where #186's sync fills it. The model page replaced it
  after Codex review noted that without a key and without the model nothing
  can transcribe, and on-device models never download by themselves. The
  saved page moved to a new key (`mobileOnboardingPage`).
- Titles stay on one line, shrinking to fit below the accessibility sizes.
- `VoiceIQKeyboardDrawing` copies the real keyboard: the suggestion row's
  cursor control, Paste last and blue Dictate pill with `TalkMark`
  (from PR #178), the letter keys, and while recording, Cancel, the timer
  and Stop in one capsule over the red level glow.
- Open VoiceiQ Settings: Settings' private addresses don't work for a
  third-party app (`settings-navigation://` has no handler; `app-prefs:` shows
  Settings' home page). The app now carries an empty `Settings.bundle`, the
  usual fix for the public URL landing on the home page, but in the iOS 27
  Simulator it still lands there. Not fixed until a TestFlight device shows
  otherwise; page 3 keeps the Apps › VoiceiQ › Keyboards path line.
- The switch page focuses its field as it opens, so the keyboard and its
  globe key are up. Above the field it shows only the VoiceiQ keyboard's top
  row, so title, row, field and status fit above the keyboard; the footer
  stays visible and becomes Start using VoiceiQ once the keyboard reports
  Full Access. It is the last page and doesn't move on by itself.
- App Review rejected a build under 5.1.1(iv): a custom screen before the
  permission prompt had an "Allow" button. Every button before a system
  prompt now says Continue, and the microphone page drops Not now, so the
  only way on is the system prompt: iPhone onboarding's microphone page, Settings ›
  Keyboard & Permissions, and the Mac first-run permission rows (microphone,
  Accessibility, Screen Recording). A denied microphone shows a short notice
  and Open Settings (Mac: the row's button becomes Open Settings).
- Design reference: Voicenotes' first-time setup on Refero (flow 14245),
  whose switch step shows a picture of its keyboard above the open system
  keyboard.

Verification:

- Mac mini, iPhone 18 Pro and iPhone SE Simulators (iOS 27), test mode with
  sync off. VoiceIQCore tests: 375 passed. The first build hit a Swift
  type-checker crash from a method reference in a ternary with nil; a typed
  `backAction` fixed it.
- Page 4 on the 18 Pro: the keyboard opens by itself; title, row, field,
  status and Skip for now sit above it. On the SE the status detail was
  clipped; with the last page's spacing cut from 16 to 12 pt it fits
  on one line above Skip for now (a7d16d50).
- All titles on one line; page 1's Continue and the denied-microphone
  notice checked.
- Fable 5.2 review over four rounds (80, 88, 84, 92), each round's
  findings fixed.
