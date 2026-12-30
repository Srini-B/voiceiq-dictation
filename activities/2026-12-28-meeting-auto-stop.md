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
looks like a hang-up. Revert the change to restore the old watcher.

## Leave with the app still running

Offer a quick stop and keep the slower automatic path. The local detector
sees app-wide audio, not a leave event. A window disappearing can mean a Space change,
and a call window or audio helper can be replaced. Neither proves a hang-up.

The watcher checks [Core Audio process I/O](https://developer.apple.com/documentation/coreaudio/audiohardwareprocess)
after input and output stop. An idle client or no remaining clients can
trigger the question after a live sample. This does not require a foreground
window or a process exit. A failed process list, PID or aggregate running
read gives no end evidence. Apple exposes no meeting ID in that interface.

The extra 100 I/O-stop simulations (50 offsets × two quiet histories) asked
at 5–9.9 s. Without a click, every stop time matched the old deadline.
Seven isolated regression tests plus three scratch simulations passed.
Making I/O loss stop automatically at 15 s failed the deadline test. Live
playback across multiple helpers, mute and helper replacement never asked.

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

## 2026-12-29: Signed Mac check after #494 and #492

On [the rebased build](https://github.com/Srini-B/voiceiq-dictation/commit/2aa16f3d27d774b10226bf9bde64481f73dd1316),
the calendar duplicate-offer check still requires a pending call. The new
binding refreshes the recording separately. All seven CallEndWatchTests
passed on the Mac mini. The release build passed notarization and Gatekeeper.

In isolated test mode a synthetic Chrome call kept the browser open. The
first question appeared at 7.1 s and cleared within 2.1 s of reconnecting.
Ignoring the next question left recording active. With prior quiet the 30 s
countdown appeared at 25.5 s, then cleared on reconnect. Keep suppressed it
through 53.6 s after audio stopped. After reconnecting and stopping audio
again, Stop now finished the same 167.14 s recording. The runner restored
the installed app and settings. No Safari or live vendor calls were tested.

## 2026-12-30: Share the calendar panel

After #499, the question and countdown use the same nonactivating panel as
the invite. The pill continues to show recording status, mute and disk
warnings instead of a second alert. A timer updates the countdown without
replacing the buttons. Each action checks the prompt ID, recording and
deadline so an old click cannot stop a later recording.
