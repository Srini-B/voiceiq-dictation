# Browser room behind a web app: no call while the browser only plays

**When:** 2026-12-07, after the 0.12.0 release review.

**Why:** Neon's final 0.12.0 review (1a4ecc4f..e112b9d6, score 96) left one
Low in `CallDetector`. Chrome plays sound without the mic (front only), an
installed non-call web app (a YouTube or Spotify app) has a window in front of
Chrome's own, or Chrome's window is minimized, and Chrome's own front window
has an idle joined Meet tab. `detectedSource` read Chrome's own page and
`browserMeeting` returned that room as a call before the web-app window order
was looked at, so the background tab gave a false meeting offer.

**What changed:** `webAppReadOrder` became `pageReadOrder` and lists the
browser itself as well as its web apps. Front only, it gives just the front
one of the browser's window and its web apps' windows, or none when none is
on screen; otherwise the browser first, then the web apps as before.
`browserMeeting` reads pages in that order. With no web app running, the
browser's own page is read as before.

**Known limit:** with a web app running, a browser that only plays and has no
window on the current Space gives no call; without web apps it still reads its
front page as before.

**Verification:** `CallAppsTests` covers the case with fakes (YouTube app in
front, Chrome minimized, Chrome in front).
