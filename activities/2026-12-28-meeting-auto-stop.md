# 2026-12-28: Shorter stop after the calling app exits

The 30 s estimate described only the pill. The previous watcher waited for
20 s of missing call audio and 45 s of quiet in parallel before showing it.
Quitting a previously live app and losing all its audio processes is stronger
evidence than a device switch or leaving a tab. Only that case gets the
short countdown. See [the Mac policy](../docs/MEETINGS.md#call-detection).

Linux Swift simulation, not device measurements: extracted the timer checks
from the original `MeetingEngine` and compared them with `CallEndWatch` at
50 first-poll offsets (0–4.9 s in 0.1 s steps) for each row. Polls were 5 s
apart before the countdown and 1 s apart during it, with no scheduler delay.

| Source after hang-up | Last sound | Before | After |
| --- | --- | --- | --- |
| App exited | At hang-up | 75–79.9 s | 15–19.9 s |
| App exited | 60 s earlier | 50–54.9 s | 15–19.9 s |
| Inactive, app open | At hang-up | 75–79.9 s | 75–79.9 s |
| Inactive, app open | 60 s earlier | 50–54.9 s | 50–54.9 s |

Five regression tests passed in isolation, using integer audio IDs for the
extracted process classifier. Disabling the fast path failed the deadline
test. Cases included late arrival, silent playback with no mic, a 45 s device
gap, pause reset, Keep, sleep, relaunch, an unreadable list, and sound or
live audio returning at zero. A long, entirely silent disconnection still
looks like a hang-up. No real Core Audio, signed Mac run or Apple builds yet.
Local only during the 0.30.0 hold. Revert the change to restore the old watcher.

## Leave with the app still running

Keep the slower path. The local detector sees app-wide audio, not a leave
event. A window disappearing from the visible list can mean a Space change,
and a call window or audio helper can be replaced. Neither proves a hang-up.

In isolated Swift simulations for Zoom, Teams and Chrome/Meet, output-only
mute lasted 120 s without stopping. With the app still running, no matching
audio objects and no sound, a hang-up and a disconnect produced the same
observations until reconnect. Treating that as an exit stopped at 15 s before
a 30 s reconnect. The fallback survived reconnects through the deadline tick
(75 s after speech, 50 s after prior quiet); at 55 s after prior quiet it was
too late. These are synthetic inputs, not traces of the vendors' clients.

`BrowserPages.page` returned the same host for two different Meet room codes.
It found no held room when another tab was selected or no windows were
readable. A closed tab can look identical. A [Chrome extension](https://developer.chrome.com/docs/extensions/reference/api/tabs#event-onRemoved)
could distinguish tab removal from activation by tab ID. VoiceiQ has no such
binding. The [Meet exit screen](https://support.google.com/meet/answer/16565148?hl=en)
offers Rejoin even during connection troubleshooting. A background room can
already show that screen (see [the web app check](2026-12-07-meet-web-app-calls.md)),
and the page tree is not always readable. A text match alone is unsafe.

[Zoom RTMS](https://developers.zoom.us/docs/rtms/event-reference/session-events),
[Teams agent events](https://learn.microsoft.com/en-us/microsoftteams/platform/apps-in-teams-meetings/meeting-apps-apis) and
[Meet subscriptions](https://developers.google.com/workspace/events/guides/events-meet)
can report participant departures. These require integrations VoiceiQ does
not have. A conference ending differs from one participant leaving, and a
participant departure alone does not establish intent to stay disconnected.
