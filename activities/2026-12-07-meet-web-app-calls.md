# 2026-12-07: A Meet call in an installed web app is named

## Why

Google Meet can be installed as a Chrome app. On macOS that app runs as its
own process, an app shim with bundle ID `com.google.Chrome.app.<id>`, and its
call window belongs to that process, not to Chrome. `CallDetector` read only
Chrome's own windows, so a call in the installed app was offered at best as
an unconfirmed look-alike named after Chrome's front tab ("news.example.com")
or "Google Chrome". Hex fixed the same gap in `43d797cbb` (MIT,
github.com/anomalyco/hex, "name a call in an installed web app (Google Meet
PWA) on macOS"); the approach is adapted from there and credited in
THIRD_PARTY_NOTICES.md.

## Change

- `CallDetector.webAppPIDs(of:in:)` (pure): the pids of the running apps
  whose bundle ID starts with the browser's ID plus `.app.`.
- `CallDetector.browserMeeting(id:page:capturing:held:webApps:read:)` (pure):
  the browser's own page decides first, by the existing rule (a meeting page
  counts when the browser captures, when the page is a joined room, or when
  it is the call already held). Only when it gives no call does it call
  `read` for each web-app pid in turn, and the first web-app page that gives
  a call by the same rule is returned. `detectedSource` returns it as a
  confirmed `.browser(bundleID: <browser>, host: …)`, so the offer, the
  recording's audio processes and the hit/miss bookkeeping stay keyed to the
  browser.
- `BrowserPages.read` is split: the AX part builds a lazy sequence of
  `BrowserPages.Window` (titles, addresses, web-area URL), and the pure
  `BrowserPages.page(of:frontOnly:seeking:)` holds the unchanged matching
  logic. Windows are still read one at a time and only until the loop stops.
  Tests build pages from window titles through it.
- Web apps are read with the same `frontOnly` and `seeking` as the browser.

## Review fixes (Neon on #301, score 78, two Mediums)

1. **A background web app could start a call while the browser only
   plays.** `frontOnly` was applied per process, so with YouTube playing in
   Chrome's front window, a Meet app's own "front" window, minimized or
   behind Chrome and showing a room (pre-join, "You left"), gave a confirmed
   call. That broke the #138 rule that a browser which only plays has only
   its front window read, and every web app's AX tree was walked every 5 s
   while Chrome played media.
2. **Web apps were read in launch order.** With an idle Teams app launched
   first and a Meet app in front, a capturing Chrome gave
   teams.microsoft.com. After a mute the held call was Teams, whose page has
   no room, so the real Meet call dropped after three misses.

Fix: the pure `CallDetector.webAppReadOrder(_:browser:windows:frontOnly:)`
takes the on-screen window list as (owner pid, layer) pairs, front to back,
and keeps layer 0 only. With `frontOnly` it returns the one web app whose
window is in front of every window of the browser and its web apps, else
none. Otherwise it returns every web app, front to back by its windows,
with those without an on-screen window last in launch order.
`detectedSource` feeds it `CGWindowListCopyWindowInfo(.optionOnScreenOnly,
.excludeDesktopElements)` (owner pid and layer need no Screen Recording,
the same read `ScreenNameSampler.callPID` does inline). `browserMeeting`
now takes the web-app list as a closure, so neither the running-apps scan
nor the window list is read when the browser's own page gives the call.
`webAppPIDs(of:in:)` is unchanged.

## Choices

- **Which browsers.** The rule is the browser's own bundle ID plus `.app.`,
  applied to every browser `CallDetector` already accepts (`CallApps.browsers`
  and apps named Chrome or Chromium). Chromium builds the shim's ID as
  `base::apple::BaseBundleID() + ".app." + [profile + "-"] + app_id`
  (`GetBundleIdentifierForShim`, chrome/browser/web_applications/os_integration/mac/web_app_shortcut_mac.mm),
  so Edge (`com.microsoft.edgemac.app.…`), Brave (`com.brave.Browser.app.…`),
  Vivaldi and Opera follow the same scheme, and Edge Beta's apps
  (`com.microsoft.edgemac.Beta.app.…`) never match Edge's prefix. Arc,
  Safari and Firefox have no such shims, so the rule finds nothing for them;
  Safari's Add to Dock web apps are named otherwise and are not read.
- **When web apps are read.** When the browser's own page gives no call, not
  only when it names no meeting: a muted owner with Meet's home page in
  Chrome's front tab and a joined room in the installed app, its window in
  front of Chrome's, still gets the call. A browser page that already gives
  a call never reads a web app.
- **Not changed.** `ScreenNameSampler.frontCallApp` (ScreenNameSampler.swift
  lines 178 and 183) skips a window whose owner is not in `CallApps.browsers`
  and reads only the browser's pid with `BrowserPages.read(pid:)`, so a call
  in an installed Meet app gets no on-screen speaker names. Speaker names
  belong to another thread.

## Risks to check on a Mac

- Chromium titles a single-window web app with the app's name only
  (`WebAppBrowserController::GetTitle`: "Google Meet", not "Meet –
  abc-defg-hij"), so the match may rest on the window's web-area URL
  (`meet.google.com/abc-defg-hij`). If Chrome keeps the shim's web tree
  closed, neither matches and the call stays a look-alike.
- The call's audio is assumed to come from Chrome's own processes (its audio
  service helper), as for a tab. Not measured.

## Checks

- Linux orb: no Swift toolchain, so nothing was compiled; the code was
  checked by reading. New tests in `CallAppsTests`:
  `testWebAppsBelongToTheirBrowser`,
  `testACallInAnInstalledWebAppIsTheBrowsersCall`,
  `testABrowserPageThatNamesTheCallReadsNoWebApp`,
  `testAnotherBrowsersWebAppIsIgnored`, and after the review
  `testOnlyAWebAppInFrontIsReadWhileTheBrowserOnlyPlays` and
  `testWebAppsAreReadFrontToBack`.
- On the Mac mini: `swift test --package-path VoiceIQCore --filter CallAppsTests`.
- Manual check needed on a Mac with a signed, notarized build: install Google
  Meet as a Chrome app (Chrome menu › Cast, save and share › Install page as
  app, or the install icon in the address bar on meet.google.com), put a
  non-call site in Chrome's front tab, join a call in the installed app, and
  confirm VoiceiQ offers the call as Google Meet ("Google Meet" or
  "meet.google.com"), confirmed, not as a look-alike named after the front
  tab or "Google Chrome". Repeat joined muted. Then, with Chrome playing a
  video in front and the Meet app minimized on a pre-join page, confirm no
  call is offered.
