# 2026-12-07: Speaker names for a Meet call in an installed web app

## Why

#301 detects a Google Meet call shown by Chrome's installed web app (its own
app-shim process, `com.google.Chrome.app.<id>`). The speaker-name sampler
still read only processes whose bundle ID is a browser's, so such a call got
no names from the screen: no tile names, no speaking marks. The Space chose
to fix it (7 Dec), reusing #301's `CallDetector.webAppPIDs`.

## What the Mac showed first (Mac mini, Chrome 158.0.8127.108)

The Meet mock installed as a Chrome app in a throwaway profile:
- The shim owns the call window (CGWindowList owner pid, `kCGWindowName`
  "Meet - abc-defg-hij"); Chrome's own pid has no window.
- The shim's AX window has no AXTitle, AXDocument or AXURL. Its title is an
  AXStaticText in the title bar ("Meet - abc-defg-hij 🔊").
- Its page tree is closed until AXEnhancedUserInterface is set on the shim
  pid; then the web area's AXURL is the Meet room and the tile names show.
  The set call answers -25208 though it works, as on Chrome itself.

## Change

- `ScreenNameSampler.callPID` counts a browser's web apps as its instances.
  With one browser instance and web apps that show no call, it keeps the
  browser, re-picked on each tick.
- `frontCallApp` reads a web app's window as its browser's
  (`webAppBrowser`). `capture` matches windows by the picked pid, so the
  shim's window is the one captured. `isChromium` is true for a shim (it
  holds no Chromium framework of its own), so the tree pulse and the Meet
  speaking reader run on it.
- `CallWindowText.address` falls back to the web area's URL
  (`BrowserPages.webAreaURL`, now internal), wherever a window's address
  decided a call page, a joined room or a Meet room. The title-bar fallback,
  `CallWindowText.title`, first written here, landed in #301.

## A Meet app titled "Google Meet" (0.12.0 release check)

The release check installed a synthetic Meet room as a Chrome app whose
manifest names it "Google Meet", as the real Meet's does. The title bar then
reads "Google Meet 🔊", which is no Meet page or room title, the page's tree is
closed, and VoiceiQ offered nothing. A Mac mini probe (Chrome 158) found the
room anyway, without opening the tree: the window's top AXGroup has AXTitle
"Meet - abc-defg-hij – Audio playing" and AXURL
https://meet.google.com/abc-defg-hij, in the app window and in a normal
Chrome window alike. So:
- `BrowserPages.webAreaURL` also takes the AXURL of the window's top group.
  Detection (#301) and `CallWindowText.address` both read it.
- `CallWindowText.title` takes the top group's title before the title bar's
  text.
- When no call is found while something plays or captures sound,
  `CallDetector` logs once per change why: for each browser with sound,
  whether it captured or played and what its own page and each web app's
  page showed (meeting page, joined room); then which bundle IDs captured and
  played. Nothing was logged before.

The probe saw Chrome's sound only in its audio-service helper
(`com.google.Chrome.helper`), never in the shim or Chrome itself; the mock
never takes the mic. The checker's room did play and took the mic, in a
normal tab too, and was still not offered; the log above is there to say why.

## Checks (Mac mini, 2026-12-07)

- VoiceIQCore on 163da4c6: CallAppsTests 13/0, full suite 565 tests, 0
  failures, 1 skipped (a layout test the Mac's ABC-India layout can't run).
  Also green on c799e770 and 358df417 (558 tests). CI green on 163da4c6.
- Meet mock as an installed Chrome app, signed and notarized builds in test
  mode, Chrome 158, scored by `meetmock/score.py`. **No wrong name in any run.**
  - c799e770: named nobody. The title bar's text is five groups down and
    `title()` stopped at depth 3, so the sampler never picked the shim.
    Fixed in 8af71f26 (taken into #301). A second run named all 3, but only
    because a diagnostic pulse had left the page's URL readable.
  - 5939e805 (same tree as 8af71f26): 3 right with 1 unnamed (Lena's first
    turn split off by diarization, as in #239), then 3 right.
  - 358df417: 3 right with 1 unnamed (reads stopped as too slow at a load
    average of 590), then 2 right with 2 unnamed (two slow ticks left Maya's
    20 s turn with 2 marked samples, under the 10 needed).
  - Control, the mock in a normal Chrome tab: 3 right, 1 unnamed.
- 172c5ac3 (signed, Chrome 158, the mock with a "Google Meet" manifest):
  VoiceIQCore 592 tests pass. The Meet app titled "Google Meet" was offered
  by itself as "Meeting in meet.google.com" and named 3 right, 0 wrong,
  1 unnamed (Lena's split-off first turn), twice; the same with the page's
  title "Google Meet"; the normal-tab control the same. A normal tab that
  plays and takes the mic was offered within 7 s with the web app
  uninstalled, installed but closed, and with the page titled "Google
  Meet": the release check's miss did not reproduce here. Chrome's sound
  and mic were only in `com.google.Chrome.helper`. A playing tab that is no
  room logged the new `call detector: no call.` line; it names each browser
  instance by pid since, after it listed Chrome twice.
- The first tick on a fresh web-app window opens the page's tree and took
  about 14 s in 2 of 4 runs; on a busy Mac a short turn can go unnamed.
- The test-mode Keychain item could not be deleted (data-protection
  keychain, -34018), as in the password-field test.

## Review

Gemini 4 Neon (agy, bluelobster), one pass on 172c5ac3: 84, with 1 Medium
and 3 Low, all fixed in the next commit:
- Medium: with Screen Recording, `frontCallApp` read a browser window's
  title only, and a web app's title is its name ("Google Meet"), so a
  recording started by hand found no Meet app. A web app's window, and an
  empty title, are now read through Accessibility, once per process.
- Low: `webAreaURL` ended its search on an empty or unreadable AXURL;
  `CallWindowText.address` took an empty AXDocument; the no-call log kept
  its last line after a call or silence, so the same reason coming back was
  not logged again, and it logged nothing for browsers without bundle IDs
  read. Each fixed as Neon proposed.
Cost: 124,389 tokens, 407 s; Gemini 5-hour 85.5% → 82.4% left, weekly
69.8% → 69.0%.
