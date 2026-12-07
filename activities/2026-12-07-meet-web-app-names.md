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

## Checks

See the PR for the Mac mini tests and the end-to-end mock run.
