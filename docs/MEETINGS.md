# Meetings on the Mac

How VoiceiQ notices a call, what audio it records, how each line goes to the
right person (AssemblyAI's speaker labels, on-device speaker separation, and
names from the call screen), and how the Meetings window shows
and exports it. Meetings use AssemblyAI's pre-recorded STT-3.7
(Universal-2 for languages it lacks), Gemini or optional TinyASR, always from the saved tracks
after the recording stops; there is no live transcript while a meeting
records. Notes and meeting chat come from the writing model (`gpt-6-luna`)
on AssemblyAI's LLM Gateway, which needs a balance on the account. Notes ask
GPT-6 models for reasoning effort medium (dictation and chat ask for none),
so the notes name far-side voices the same way from run to run and assign
owners correctly; they take about 40 s, in the background, and allow up to
32,000 output tokens, reasoning included. A reply cut off at that limit
fails the notes, with its own message, instead of being asked again. Each
notes request has 15 minutes, rate-limit waits included. Cloud transcription waits
with its audio until the approved provider can be reached. [TinyASR](ON_DEVICE.md#meetings) saves a local transcript before waiting for online notes. What is sent,
and the notes prompt, are covered in
[PRIVACY.md](PRIVACY.md) and [design/meeting-prompt-rulebook.md](design/meeting-prompt-rulebook.md).

## Summary length on Mac

In Settings → Dictation → Meeting summary, choose Short for one or two
sentences or Detailed (the default) for a recap that follows the discussion.
Open settings windows follow the saved choice. With iCloud sync on, your
other Macs share it too.
The choice applies when VoiceiQ writes or regenerates notes. Both prompts
ask for every decision and action item, including owners and deadlines.
Changing the setting leaves saved notes alone. The credit below Summary
shows the writing model requested for those notes. Older notes and imports
without a recorded model show no credit.

## On-device transcription

`MeetingEngine` saves the local choice in `MeetingMeta` at recording start. `MeetingTranscriber.localWords` runs TinyASR over the uncut mono mix, then aligns word times with the speaker model's room or far-side intervals. On a call, words heard mainly on the microphone belong to you. Simultaneous speech can be lost in the mix. `SpeakerVoices.keep` reuses the cached intervals and embeddings to match known voices. Local failures never retry through a cloud recognizer.

## The cloud transcription request

`AssemblyAIClient.transcribeSpeakers` uploads FLAC audio and starts a
transcript with `speaker_labels` where the request should tell voices
apart; the words come back with their times and speaker labels.
`MeetingTranscriber` sends only the stretches with speech, cut into windows
of an hour of speech each (AssemblyAI takes files of up to 10 hours and
tells voices apart better with more of each). Every window
after the first starts with reference clips of the speakers already found, so
a speaker keeps one id across a long call (`SpeakerLinker`). Finished windows
are cached beside the audio for retries. Mixed calls use v12 for both
providers, even without quiet speech. Earlier windows can contain owner
labels that would select the wrong reference clips for later requests.
For rooms and separate tracks, VoiceiQ compares each request’s cuts with
0.29.0. Identical cuts reuse v10 if either track had quiet speech, otherwise
v8 for AssemblyAI or v9 for Gemini. Changed cuts use v11. Room and far-side
requests use the speakers in earlier windows as references, so a changed
window also changes the remaining requests on that track. Mic windows are
independent. Compatible v11 results from pre-release builds remain usable.
If a retry would replace saved windows, automatic recovery and Split speakers
again stop before the first new request, even if only the far side changed.
Press **Retry** after the cost warning to resend audio to the approved
provider. The provider may charge again. The v11 or v12 cache holds a local
`replacement-approved` marker for that meeting and provider until all
tracks finish, so a network interruption can resume the same request.
The marker never replaces provider approval. The warning itself leaves
the saved transcript intact.

Normally, a 100 ms window must clear the quietest decile by 10 dB and
exceed −70 dBFS. In a recording with little silence, the quietest decile
can be the quieter speaker. With at least 6 dB of contrast between deciles,
VoiceiQ also keeps windows above −42 dBFS with a repeating waveform in the
voice pitch range. VoiceiQ subtracts the sample mean for the pitch check only.
If the same 100 or 120 Hz tone accounts for over 70% of the centered energy
in five consecutive windows and its second and third harmonics together
carry less than 5% in each, those windows don't get the quiet-voice exception.
The hum check uses the full 100 ms to distinguish nearby pitches such as
116 Hz. The repetition check still uses the middle 50 ms.
This targets persistent mains hum, not every steady sound. Other pitched
backgrounds, sounds above the normal threshold and padding may still be sent.

With Gemini as the provider, `GeminiClient.transcribeSpeakers` sends the
same windows to Gemini Transcribe 1 in verbatim mode, with
`diarization_mode: "speaker"` and word timestamps in one request. Every
choice follows ai.google.dev/gemini-api/docs/transcribe (read 2026-12-11):

- Speaker labels cover up to 8 speakers on audio up to 15 minutes
  ("Speaker diarization"). For longer audio the docs say to "split
  recordings into segments of 15 minutes or less" (the section's note and
  "Limitations"). Gemini windows include the 0.3 seconds of silence after
  each speech region in the 10-minute budget. That leaves five minutes
  for the reference clips and their gaps. A window that still comes out longer
  goes without labels, the docs' other option ("disable diarization").
- Labels and timestamps come in one request ("Word-level timestamps": "For
  recordings up to 15 minutes, you can combine `diarization_mode` and
  `timestamp_granularities`").
- The docs say nothing on keeping a speaker's label across segments. The
  windows are linked by the same `SpeakerLinker` reference clips as for
  AssemblyAI. To stay within 8 voices a request, a Gemini window carries
  clips of at most 7 known speakers, those heard longest, and leaves one
  label for a new voice. In a meeting of more than 8 people, a speaker
  with no clips in a window comes back as a new speaker. The on-device
  voice names (Names from voices) still match them by voice.
- Windows over 10 minutes run as background interactions and are polled
  ("Best practices": "Use background mode for multi-hour recordings").
  A throttled poll waits at least as long as `Retry-After` or `retryDelay`
  requests, or stops if the next poll would miss the deadline. If the
  connection stays down, the recording waits for reconnect. Switching to
  a provider with a usable key also retries waiting meetings, starting
  with the step that failed. A usable key save or provider switch cancels
  the old retry timer. If the new attempt fails again, the next retry
  starts at five minutes instead of inheriting a delay of up to an hour.
- Custom vocabulary carries the Dictionary, up to 1,000 terms ("Custom
  vocabulary").

What a request holds depends on the mic:

- **Echo-free mic on a call** (`CallAudio.micIsEchoFree`, the usual case with
  headphones or after `EchoCanceller`): each track is sent on its own
  (`MeetingTranscriber.transcribeTracks`). Every word from the mic is the
  note owner's; the far side's requests hold only the system track, so AssemblyAI
  tells apart only the other people. Double-talk survives because each voice
  is on its own track. Cached as `mic-N.json` and `far-N.json`. The owner's
  voice can still leak into the far track (a remote mic picks it up, or one
  headset bleeds into the others) and come back as a far-side speaker
  repeating the owner. `MeetingTranscriber.droppingOwnerEcho` looks at each
  far-side speaker's words split at a 1 s pause, and in each run at the
  stretch from the first word that matches an owner word starting within
  0.5 s to the last. That stretch goes when three or more of its words, and
  at least 60% of them, match; the run's words before and after it stay, so a
  reply the same voice starts right after the leak is kept. A short "yeah"
  or "okay" over the owner stays. On AMI ES2004a the leak was a fifth
  speaker of 120 s.
- **Otherwise** (speakerphone echo the canceller could not remove, or a
  recording with no far side): both tracks as one levelled timeline
  (`CallAudio.samples`), as before. Cached as `N.json`.

Measured 2026-11-26 on AMI ES2004a as a call (one headset as the mic, the
other three summed as the far side), with Gemini as the provider: the mixed
request lost one of the four people and put 73.5% of words under the right person; the far side alone
found all three remote voices at 83.8%. The 2026-09-27 finding that a
far-side-only request returns a fraction of the speech held for the models of
that time, not `gemini-3.5-transcribe`.

## Who said what on the far side

On every call, the on-device speaker model (pyannote community-1, 21.6 MB,
in Settings as Speaker Separation) runs over the whole system track and
decides which far-side person said each word (`MeetingTranscriber.splitFarSide`,
cached as `transcribe-far-speakers-v2.json` with each voice). AssemblyAI's own far-side labels are
kept only when the model is unavailable or heard nobody. In an outside test
Gemini, the provider before 0.8.0, got the speaker count right in 16 of 36
runs; the model got 31 of 33 in ours
([activities/2026-11-06-offline-speaker-diarizer.md](../activities/2026-11-06-offline-speaker-diarizer.md)).
When the model is missing, the first meeting that needs it downloads it
(`MeetingEngine.farSideDiarizer`; an iPhone on cellular data asks first).
A download that failed, offline say, is tried again by the next meeting,
and Settings shows the failed row with Retry. Nothing the model hears
leaves the device. The decision is in
[activities/2026-11-26-meeting-speakers-hybrid.md](../activities/2026-11-26-meeting-speakers-hybrid.md).

`LocalMeetingJob` uses FluidAudio's default `clustering.warmStartFa` (0.1 in
0.18.8) for both automatic and fixed speaker counts. FluidAudio raised it
because 0.07 merged quiet speakers on real calls. VoiceiQ's
[12 AMI tracks](../activities/2026-12-21-ami-warm-start.md) showed the same
speaker counts and voice matches at both settings.

When Core ML fails a prediction ("Unable to compute the asynchronous
prediction using ML Program"), the model runs again after 2 s, then after
5 s on the CPU alone (`FarSideSpeakers.retrying`). If it still fails, the
far side keeps AssemblyAI's labels and the meeting is marked
(`MeetingMeta.speakersUnsplit`): the Mac and iPhone say some people may be
shown as one speaker and offer **Split speakers again**, a Retry that reuses
compatible transcription windows. If older mixed labels cannot be reused,
the split stops at the same cost warning. Both ask first, since the run replaces transcript
edits. Only the Mac that recorded the meeting has its audio, so a synced copy
says to split it there
([activities/2026-11-28-speaker-model-retry.md](../activities/2026-11-28-speaker-model-retry.md)).

A cluster of fewer than 10 chunk embeddings whose voice is within 0.4
(cosine distance) of one other cluster with 10 or more, and at least 0.2
nearer to it than to any other, is a piece of that speaker the clustering
split off, and joins it (`LocalMeetingJob.merges`). MEASURED 2026-12-08 with
`eval/meetings` DiarizeProbe on 17 recordings (the Meet mock, AMI ES2004a-d,
IS1009a and TS3003a as far sides and rooms, s1-s4): the Meet mock's Lena
Fischer came back as a 7-chunk cluster for her first turn, 0.304 from her
own voice and 0.92 from the next, which is why her first turn stayed
unnamed; no other cluster in the 17 had fewer than 10 chunks.

A far-side voice the model hears for less than 1% of the meeting is not a
participant: each of its words goes to the nearest word of another far-side
voice (`MeetingTranscriber.foldingStrayVoices`). On AMI ES2004a it was 8.7 s
of overlapping "yeah" and "okay".

A speaker's turn that runs past 20 s ends at its next sentence end, so a long
answer reads as paragraphs (`MeetingTranscriber.paragraphSeconds`). The
transcript views show them under one heading with the turn's first time.
On Mac, click the heading time or a later line's time to play from that
line. The waveform and transcript control the same player. A second click
while the audio loads changes the starting point. Without audio the times
stay plain text. You can still select text across lines.

## Call detection

Turning off **Offer to record calls** withdraws the current offer, including
one waiting for dictation to finish. Option-M then starts without a detected
app or site. An existing recording keeps its source and call-end watch, and
dictation continues. Turning detection back on requires two fresh hits, even
for the same call. An explicit dismissal's quiet period still applies.

`CallDetector` polls every 5 s (two hits on the same call to offer, three
misses to drop the offer) and reads which processes have running input and
output from Core Audio's process objects
(`kAudioHardwarePropertyProcessObjectList`, macOS 14.2+). A helper process is
mapped to its app with `responsibility_get_pid_responsible_for_pid`, and a
running app whose bundle sits inside another app's bundle (Chrome's "Google
Chrome Helper", Granola's "Granola Helper (MacOSMicAppsWithDevices)") stands
for that app: the app is what the lists match and what the offer names
(`CallDetector.containingApp`). It offers to record when one of these rules
matches. Rules 1 to 3 win over rule 4, whatever order the apps come in:

1. a system call daemon (`avconferenced`, `callservicesd`) captures the mic:
   FaceTime and iPhone calls relayed to the Mac, which have no app process on
   the mic. Shown as "FaceTime or phone";
2. an app in `CallApps.known` (Zoom, Teams, FaceTime, Phone, WhatsApp, Slack,
   Discord, Webex, Skype, Messages, Telegram, Signal, Viber, LINE, WeChat,
   Messenger, Chime, GoTo, RingCentral, Tencent Meeting, DingTalk, Around,
   Tuple, Element, Lark, Feishu, Pop, Zoho Meeting, Jitsi Meet, Gather, 8x8
   Work, Dialpad, Vonage Business, Wire, Threema, Threema Work, KakaoTalk,
   Zalo, Mattermost, Zoiper, Bria) captures the mic. Apps that also record
   voice notes (`CallApps.voiceNoteApps`: Slack, WhatsApp, Messages, Telegram,
   Signal, Viber, LINE, WeChat, Messenger, Lark, Feishu, Wire, Threema,
   KakaoTalk, Zalo, Mattermost) count only while they also play sound, so a
   voice note does not raise the offer. Each bundle ID added on 2026-11-17 was
   read from the vendor's installer or the App Store, not guessed; Whereby is
   browser-only. VooV Meeting, WeCom, Aircall, Quo, Nextcloud Talk and Roam
   were added on 2026-12-03 with Hex's bundle IDs (`bac83123e`); WeCom,
   Nextcloud Talk and Roam are voice-note apps;
3. a browser (`CallApps.browsers`, which includes Helium, Dia, Comet, Orion, Aside,
   Safari Technology Preview and Edge Beta, Dev and Canary, or any app named
   Chrome or Chromium) captures the mic on a page in `CallApps.meetingPages`
   (since 2026-12-03 also Cal.com Video, Brave Talk, LiveKit Meet,
   SimplePractice, Element Call and FaceTime on the web, on their call pages
   only, and Meet titles with an en or em dash, "Meet – Design sync"; Meet's
   title entries count only at the start of a title, so "Google Meet – Help"
   is no call),
   or plays sound while its front page is a joined call room
   (`CallApps.isCallRoom`, by address: a Meet code, a Zoom web-client
   meeting, a Whereby, Jitsi, Talky or 8x8 room, a Slack huddle, a vdo.ninja
   room; by title only when no address can be read). Not a home or post-call
   page, and not chat sites such as WhatsApp Web that play voice messages. The
   sound is the whole browser's, so a room in a back window does not start a
   call, and only the front page of a browser that only plays is read. A call
   already offered or recording stays while its browser plays and any window
   shows its page, so a muted owner can switch tabs. Playing alone counts since
   2026-11-28: the live-call probe's owner joined vdo.ninja holding no mic, as
   a muted owner can, and got no offer. Pages are matched
   against window titles and the URL of each window's `AXWebArea` (searched 9
   levels deep, 300 elements at most, as FluidVoice does for Safari). The
   offer names the page's host ("meet.google.com"); a page found only by its
   title gets the name in `CallApps.meetingTitles` ("Google Meet").
   Since 2026-12-07 the browser's installed web apps count as the browser:
   Google Meet installed as a Chrome app shows its call window from its own
   process (`com.google.Chrome.app.<id>`), not Chrome's, while the audio is
   taken to come from Chrome's own processes (not yet measured on a Mac,
   activities/2026-12-07-meet-web-app-calls.md). When the browser's own
   pages give no call by the rules above, `CallDetector` reads the windows
   of each running app whose bundle ID is the browser's plus `.app.`
   (`webAppPIDs`), the same way, and the first one that gives a call is the
   browser's call, confirmed
   (`browserMeeting`; from Hex `43d797cbb`). The web apps' windows count as
   the browser's windows (`pageReadOrder`, by the on-screen window list,
   which needs no permission): the browser's own pages come first, then web
   apps front to back by their on-screen windows, those with none last, so
   an idle Teams app launched earlier does not name the call a Meet app in
   front shows. A browser that only plays has only the front one of its own
   window and its web apps' windows read, and none when none is on screen,
   so a room in a back, minimized or hidden window does not start a call
   (Neon on #301), the browser's own included: an idle joined Meet tab
   behind a YouTube web app gives no call (Neon on 0.12.0). With no web app
   running, the browser's own front page is read as before. Every Chromium browser names its
   web apps so (Edge `com.microsoft.edgemac.app.…`, Brave
   `com.brave.Browser.app.…`); one browser's web apps are never another's.
   Safari's web apps (Add to Dock) are named otherwise and are not read.
   A web app's window has no AXTitle and, unless AXEnhancedUserInterface is
   on, no page address (measured on Chrome 158), so each window's title is
   read with `CallWindowText.title`, which falls back to the title bar's
   text ("Meet - abc-defg-hij 🔊"), and the web app is matched by that title;
4. a browser on any other page both captures the mic and plays sound, except
   the pages in `CallApps.notCallPages` (ChatGPT, Claude, Gemini, Chrome
   Remote Desktop). `CallDetector` keeps the first such browser as
   `lookalike` and returns it only when no app or page matches rules 2 and 3.

No other app is a call, however it uses the mic. Until 2026-11-17 rule 4
covered every app with two-way audio, and each new kind of app it caught
needed an exclusion: Jump Desktop Connect (2026-10-23), Superwhisper
(2026-11-02), and then Granola's helper and the Jump Desktop viewer, which
have their own bundle IDs and so missed the list
(`activities/2026-11-17-meeting-offer-only-for-call-apps.md`). Recorders,
dictation, remote desktop clients, and virtual machines all capture and play
sound, so the exclusion list could never be complete. A call app that is not
in `CallApps.known` gets no offer; Option-M still records it.

When a known app, a call daemon, or a meeting page is seen on two polls in a
row while the offer is for a tab that only looked like a call (rule 4), it
replaces the offer. A browser call is never replaced by a rule 4 tab of the
same browser: the page is read from the front tab, but the audio is the
whole browser's, so switching tabs during a call, on a meeting page or not,
is not a new call. The offer is dropped
after three polls without its call, even when another source shows on them,
so a call that ended gives way to the next one. A recording in progress
keeps its call.

Pressing × on the offer keeps that app, or that site in a browser, from
being offered again for 30 minutes (`MeetingEngine.dismissedQuiet`), so a
huddle that drops and is rejoined does not ask again. An offer that folds
away on its own after 30 s hides only that call. Option-M still records
during the quiet time. FluidVoice holds back a dismissed app the same way.

VoiceiQ's own processes never count.

**When the call ends (macOS 14.2+).** `MeetingEngine.watchForCallEnd`
checks the recorded source every 5 s, then every second while asking or counting down.
`CallEndWatch` waits until it sees a live call during recording. Silence,
the end of a calendar event and a withdrawn offer never arm it.

After Leave, the app or browser can stay open. If its audio input, output
and process I/O have stopped for 5 s and both tracks are quiet for 5 s,
the calendar alert panel asks **Did the meeting end?** for up to 10 s.
It shows the recorded invite title, or the app or site when no title is
available. The recording pill keeps its normal controls and warnings.
End prompts work even when calendar start alerts are off. Choose **Stop now**
to finish or **Keep recording** to suppress automatic stop. Ignoring the
question leaves the normal deadline unchanged. If both tracks stay quiet,
the question appears about 5–10 s after the app stops audio, even with the
call tab in the background. If the mic still picks up speech, the question
can take longer than 10 s because both tracks need 5 s of quiet.
A reconnect can also cause a temporary gap, so the question has no countdown.
Switching tabs alone does nothing. Another tab using audio can prevent the
question because Core Audio reports processes, not individual tabs.

- If the app stays open, automatic stop requires 20 s without live call audio
  and 45 s of quiet on both tracks (about −40 dBFS, `SoundClock`). These
  overlap, then the panel counts down 30 s. FaceTime and relayed phone calls
  skip the early question and use this slower path because system services
  can carry the call after the window or app closes.
- If the app or whole browser seen live exits and no matching audio process
  remains for 5 s, both tracks must also be quiet for 5 s. The panel then
  counts down 10 s. Expect about 15–20 s from exit in a quiet room.

Stop now finishes immediately. Keep recording suppresses both paths until
VoiceiQ detects live audio from the same app or browser again. On an unlocked
Mac, playback in another tab of that browser can reset Keep recording even
if the call never resumes. When playback stops, the watcher can ask again
or start a countdown once the conditions above are met.

Pause clears the countdown. The watcher
rechecks the source and both tracks through the last tick. A failed process
list read cancels the countdown. Without per-process audio (older Macs and
iPhone), or without a detected source, stop manually.

While the screen is locked, a browser call counts only while
the browser captures the mic (`CallProcesses.isLive`): a browser can keep
its output open after the call hangs up as the Mac locks, and the recording
would otherwise run on. A call app keeps its output counting, since some
let go of the mic on mute. Hex does the same (`092a9b33`).
Option-M or Record pressed while a call is detected records that call, so
it stops the same way.

**Calendar (Mac and iPhone).** With **Use calendar for meeting notes** on
(off by default; turning it on asks for calendar access), a recording takes
the calendar event it falls in: an event that started before it or starts
within 10 minutes, not all-day, cancelled, free or declined, with other
people invited or a Zoom, Meet, Teams, Webex or Slack link
(`CalendarMeetings.event(at:source:)`). When several events fit, it takes
the one whose call link names the detected call's service, else the only
one under way, else the only one about to start; events that nothing tells
apart give none. When VoiceiQ knows the call service, it rejects even a
single event if its only recognized call links point to another service.
An explicit **Join and Record** choice still takes precedence.
The event title shows in the list until the notes
have one, and the notes request gets the title and up to 30 invitees' names
for the title and name spellings (`MeetingMeta.calendarEvent`). Hex reads
the calendar the same way.

**Next meeting (Mac and iPhone).** With the calendar connected, the next
meeting by the same rules, up to a week ahead, shows at the top of Meetings
on the Mac (`NextMeetingCard`, above Record), at the top of Notes on iPhone and iPad
(`NextMeetingSection`), and in the Mac menu-bar menu under the status line.
It shows the title and when it starts ("in 12 min" within the hour, else
the time, "Tomorrow 10:00 AM" or "Wed 10:00 AM"). One that started up to 10
minutes ago still shows, as "Now", so a late joiner can still join it. When
the invite's link, location or notes hold a Zoom, Google Meet, Teams or Webex
https link, a button joins it; Slack links are not offered, since an
invite's slack.com link is rarely the call. On the Mac the card's button and
the menu item (`NextMeetingButton`) read:

- **Join Zoom and Record**: starts a recording, then opens the link, so the
  call is recorded from its first second. The recording has no call source,
  so it records all system audio and is not stopped when the call ends. The
  button reads the same when call detection hears a Zoom call: detection
  knows the service, not the meeting, so that call may be another one.
  Speaker names are read from the linked app's window once it opens (Zoom,
  Teams, Webex), or from a browser tab showing a meeting page (Google Meet),
  never from another call app left open.
- **In Progress**, disabled, while any recording runs.

The recording takes the joined event's title and invitees
(`Upcoming.event`), not whatever event the clock falls in, so a meeting
joined early is still named right. A recording started from the menu shows
the pill, with its Stop, even when Accessibility is not granted. On iPhone
the button is **Join Zoom** alone, since the phone cannot record calls.
The screens refresh every 30 seconds, whenever the calendar changes and when
the calendar setting changes (`NextMeetingModel`); the menu reads the calendar each time it opens
(`CalendarMeetings.next(after:)`). With the calendar off or access denied,
nothing shows.

**Meeting start alerts (Mac only).** Connect the calendar, then turn on
**Notify me when meetings start**. While VoiceiQ is running, one floating
panel shows the invite title, service (when known) and start time. An untitled
invite shows “Meeting”. Hover over a truncated title to read it in full.
The panel does not take keyboard focus or post a second alert to Notification
Center. It does not use macOS notification permissions or Focus filters.

![Short invite with a Zoom link](images/meeting-start-linked.png)
![Long invite without a link](images/meeting-start-room.png)

Choose **Join & Record** to record and open the supported link, or **Record**
for an invite without one. **Dismiss** never records. The panel stays until
answered, withdrawn or the event ends. If you join on your own and VoiceiQ
detects a matching call, the same panel switches to **Record**, even if a
previous recording failed to start. VoiceiQ won’t reopen the link or show
a second pill. If you already dismissed the invite,
neither prompt appears. The **Record** offer for a detected call closes when
detection stops or recording starts. Detection knows the service, not the meeting ID.
**Offer to record calls** remains a separate setting.

`MeetingNotifications` checks EventKit every minute, at starts and ends, and
on calendar, setting, activation and recording changes. It shows one start at
a time and skips starts missed by more than a minute. It checks calendar access,
occurrence, start, link and end again before recording. A cancelled or moved
invite or a changed link invalidates the old action. Recording actions leave
active dictation and recordings alone. Event end only withdraws the offer.

WebKit's XPC services (`com.apple.WebKit.*`, such as "Safari Graphics and
Media") are skipped. macOS lists them as running apps, and Safari's GPU
process captures the mic itself, so it used to win before Safari and the
call was recorded as an app with no windows. Safari is found through the
helper's responsible process instead, and its Meet page is read as usual.

Before macOS 14.2 only rules 2 and 3 apply, on the global "mic in use" bit.

The daemon names in rule 1 come from Apple's process layout; a relayed
iPhone call was not available to test on the development Mac.

## Low disk space on Mac

VoiceiQ checks the volume that holds the meeting folder when recording starts
and every 30 seconds after each check. Below 100 MB, the pill says **Low disk
space · Recording may stop**. The warning clears when free space reaches
100 MB. An unreadable volume leaves the last warning unchanged.

Below 50 MB, VoiceiQ stops immediately, even if space dropped too fast for a
warning. It also stops if either track fails to write audio or silence.
VoiceiQ closes both CAF files and keeps what it wrote. A write failure can
leave gaps. Free up space, open the meeting, and press **Retry** to transcribe
it. If VoiceiQ couldn't save the meeting status, reopen the app after freeing
space so it can recover the interrupted recording.

For a signed check in [test mode](DEBUG_LOG.md), set both `DebugDataFolder`
and `DebugDisableCloudSync`. Write `75000000` to `free-bytes` in the test
folder before starting a meeting. Replace it with `40000000` to stop at the
next check. Remove the file to restore real readings for recordings and model
downloads. Never fill the disk to test this.

## Pause and resume on Mac and iPhone

On Mac, choose **Pause recording** below Stop in Meetings, or hover over
the recording pill and press Pause. On iPhone, use Pause beside Stop in
Notes, in the Home dock or in the Live Activity. **Paused** freezes the
timer and waveform. Resume continues the same meeting with the same mute
settings. Stop also works while paused, including Option-M on Mac.

The audio devices remain open, so the system microphone indicator can stay
on. `MeetingClock` drops paused input before conversion and trims buffers
that cross Resume using the first sample's host time. Each track resumes at
the same active time, filling missing active frames with silence. Paused time
doesn't count toward the saved duration or speaker offsets. Stop processes
the resulting files once for one transcript and one set of notes. Pause
doesn't mute the call itself or pause separate dictations.

The meeting clock starts when the mic starts or delivers its first buffer,
whichever comes first. Connecting a headset or falling back to another mic
before capture adds no time or silence. Changing routes during recording
keeps that clock. If either track reports a write error, both Mac inputs
reject new buffers while Stop finishes.

## What a meeting records

A meeting folder holds two tracks: `mic.caf` and `system.caf`. On a detected
call, both come from the call alone. When the recording starts,
`CallDetector.processes(for:)` returns the call's `CallProcesses`:

- `objects`: the Core Audio process objects of the call app, of every helper
  it is responsible for (Chrome's audio service, Safari's WebKit GPU
  process) or whose executable sits inside the app's bundle, and, for FaceTime and Phone (`CallApps.daemonCallApps`), of the
  call daemons that carry the audio.
- `inputDevice`: the first device with input channels that the first of
  those processes with running input captures. A process can list
  output-only devices (the built-in speakers) there, and the mic track never
  follows one (`CallDetector.firstInput`, from Hex `657aa0cf`).

`SystemAudioTap` taps only those processes
(`CATapDescription(stereoMixdownOfProcesses:)`). The tap takes their sound
before it reaches an output device, so music, notifications, and other apps
stay out of `system.caf`, and the speakers or headphones the call plays to
make no difference. `MicTap` records `inputDevice` (`MicTap(url:device:)`).
If that device fails to start, or fails after its retries later on, it
records the default input instead, and `MicTap.use(device:)` ignores that
device for 60 s (`failedBackoff`), so a call that keeps reporting it does not
stop the default every 5 s.

While the meeting records, `MeetingEngine.follow` resolves the processes
again every 5 s. `SystemAudioTap.follow(processes:)` writes a new tap
description with the same UUID onto the running tap when the set changed,
for example when Chrome restarts its audio service mid-call. `MicTap.use(device:)`
moves the mic track when the call moves to another input.

**Output changes and silent taps.** A process tap hears its processes
whichever device they play to (checked with `tapprobe` on macOS 27,
2026-11-28), so the rebuild on an output move is a precaution kept from Hex.
When the default output changes mid-meeting
(headphones in or out), or `system.caf` stays quiet (no sample above about
−72 dBFS, `SystemTapWatch.quietPeak`) while the tapped processes (all audio:
the default output) still play, `SystemAudioTap` starts a new tap on the same processes before it stops
the old one, and writes into the same file. The time between the old tap's
last buffer and the new one's first is written as silence
(`SystemTapWatch.gapFrames`, gaps under 50 ms are ignored), so `system.caf`
stays aligned with `mic.caf`. A new tap that fails to start leaves the old one
running and is tried again up to five times. The first wait is 15 s from the
start of the recording, and 60 s once the track has carried sound, so the
owner's long turn does not rebuild the tap under the far side's reply. A
rebuild restarts the count without waiting for sound, so a replacement that
also delivers only quiet is rebuilt again after four times the wait, then
sixteen times, until the track carries sound, so a call that is really quiet while its app plays digital
silence is not rebuilt over and over. A retry from an older rebuild gives up
once a newer one has started. The mic track (`MicTap`) writes the time a
device move took as silence too, so it stays aligned with the system track
after an AirPods switch. Before 2026-11-26, switching headphones mid-call could leave the
rest of `system.caf` silent. From Hex (`5704885d`, `4a3e9d49`); not yet
measured on a live call.

**Mic not recording** appears in the Mac pill and Meetings window if a
started input hasn't delivered its first nonempty buffer after five seconds.
The microphone monitor checks once a second. Check the input in Sound settings.
The call track keeps recording. Even a buffer of digital silence clears the
warning. A mute, excluded dictation or pause suppresses the warning, and a
new input gets its own five seconds. This checks startup, not a later stall.
`MeetingClock.Track` places each Mac track's first buffer on the same active
timeline. A replacement mic fills only the time missing from the existing
file. Silence preserves timing but can't restore speech the mic never sent.

**Leave dictation out of meeting recordings** is off by default in Settings ›
Dictation, below **Offer to record calls**. Turn it on before dictating.
VoiceiQ records silence on your meeting mic track while it captures dictation,
including a dictation you cancel. With timestamped mic audio, the meeting
keeps speech from Stop or Cancel onward, even while VoiceiQ checks the text field.
If the mic gives no time for a buffer, VoiceiQ keeps it silent until the recorder
finishes draining. The call audio keeps recording in sync.
This does not mute you on the call. A mic you muted by hand stays muted.

**Mute my mic.** While a meeting records, the Meetings window shows **Mute
my mic** under Stop recording, and the pill, when the pointer is on it, has a
mic button beside the trash can (`pillMeetingMuteTapped`). Muted, `mic.caf` records silence of the same
length, so the timeline stays aligned, and the far side keeps recording;
the compact pill shows a red slashed mic. VoiceiQ also asks macOS to mute the
recording mic for every app using it. The call app's own mute icon may not change.
Other microphones stay live.

**Check the pill before you speak.** The pill names the mic when Core Audio
confirms its input mute. **Muted in VoiceiQ only** means other apps may still
hear you. Mute in the call app too. This can happen if the input lacks a
writable whole-device mute or the call uses a different mic. `MicTap` matches
the recording input's UID against the call input when known, otherwise the
Mac default. VoiceiQ never changes input gain or switches devices to mute.

**Unmute** turns the named mic back on for all apps using it. **Unmute in
VoiceiQ** resumes only the local track. If the mic refuses to unmute, check its
physical switch and **Sound settings**. Stopping, discarding, changing inputs,
and quitting leave the device mute alone. A new meeting checks its own input.
Dictation still warns about a muted default input and links to Sound settings.
Some inputs do not report mute, so no warning does not guarantee audio.

**Discard.** Hover over the pill and click the trash can beside Stop.
Choose **Discard?** to delete the recording or **Keep** to continue.
Keep covers the trash can so a double-click keeps the recording.
Moving the pointer away also keeps it. The Meetings window has a trash button beside
Mute my mic, which asks for confirmation in a dialog. Discard
(`MeetingEngine.discardRecording`) stops both tracks, skips transcription
and notes, and deletes the meeting's folder through `MeetingStore.delete`,
not to the Trash; the pill shows "Recording discarded". Nothing was sent to
iCloud while it recorded (only finished meetings go up), and the delete is
sent like any other. If the folder can't be deleted, the meeting stays in
the list as failed with its audio, so it can be deleted by hand. Nothing
discards without that confirmation. From Hex (`01e5209b`).

**The pill's buttons.** The pill's panel never becomes key, so macOS draws
system bordered buttons there in their inactive grey: Discard and Keep
looked the same. Start, Keep and Discard are
`PillChip`s, capsules the pill fills itself: blue `#0B57D0` for Start, red
`#B3261E` for Discard (white text at 6.4:1 and 6.5:1; the
brand red `gRed` gives 3.9:1), and a grey tint for the others. The
recording pill's level bars are one colour, the Meetings window meter's
green (`gGreen`).

**Making notes.** After Stop, the pill shows "Making notes…" while
`MeetingEngine.processing` is not empty and nothing records
(`PillState.meetingNotes`, from `MeetingHUDController.restingState`). Saved
notes replace it with the success check (`onNotesReady`); notes that fail
fold it back to the resting pill. A Redo notes or Retry from the Meetings
window shows it too.

With no call detected (a recording started by hand), or when none of the
call app's processes has audio open at the start, `system.caf` is a global
tap of all system audio and `mic.caf` records the default input. Nothing
follows the call then. Before macOS 14.2 there is no process list, and
`processes(for:)` returns nil.

A call in a browser is tapped as the browser's processes, and Chrome plays
every tab through one audio service. Sound from another tab of the same
browser (a video, say) is in `system.caf` with the call. Core Audio has no
per-tab process, so this is not fixable at the tap.

Measured on the Mac mini with a notarized build: during a call in Chrome,
`afplay` played other speech. The sound envelope of `system.caf` matched the
call clip at 0.998 and the other speech at 0.391. Two unrelated clips match
at about 0.30. With no call detected, the recording held all the audio. A
call that uses a mic other than the default was not tested, because the Mac
mini has one input. The decisions are in
[activities/2026-11-06-meeting-speaker-attribution.md](../activities/2026-11-06-meeting-speaker-attribution.md).

## The note owner

The owner is everything on the mic when the tracks go separately, and otherwise the speaker heard from the mic and not from the far side
(`MeetingTranscriber.markOwner`). This runs only when the recording is a call
(`CallAudio.isOnline`): at least 5 s of far-side speech when the recording
started on a detected call (`MeetingMeta.source`), and 20 s otherwise.
A system-track window counts as far-side speech only above -70 dBFS and
10 dB over the track's room tone. The quieter-voice exception for transcription
doesn't change call detection. A silent or hissing track (nothing played on the Mac) has none; before 2026-12-08 its silence counted
as far-side speech, so a 20 s room recording on the Mac read as a call.
Unless the mic is echo-free, a window also has to be at least as loud,
against the system track's speech level, as the mic is against its own; a
mic window at its room tone (headphones) passes. Mixed calls use the
0.29.0 speaker rule. A recovered quiet system word counts as remote if the
mic is inactive, the mic also recovered a quiet word, or the system wins
the same relative comparison. Other active mic windows count for the owner.
Background noise and echo can still cause mistakes. Echo-free tracks can
count both voices during overlap, including pitched system speech more
than 15 dB below the loud reference. Up to
0.13.0 even a silent mic took part in the comparison. Its room tone measured
against its "speech level" let only the
far side's loudest windows count: a short Meet call heard on headphones
counted 3.0 s of its 25.5 s and was read as a room.
Before 2026-10-27 every recording needed 20 s. A 2.5-minute Meet call had
15.9 s, so the owner became an ordinary speaker and got a participant's name
from the screen.

## How many people the call had

`ScreenSpeakerNames.expectedRemote` counts the other people the call showed:
the participants button read off the window
(`ScreenSpeakerNames.participantCount`, a count seen in at least two
snapshots, less one). It is used three ways:

- `MeetingTranscriber.place` maps a lone new far-side label onto the only
  known remote speaker only when the reference clip got no label of its own
  and the call showed at most one other person. With two or more, a new
  voice becomes a new speaker.
- `ScreenNames.remote` keeps the count and `ScreenNames.probablyMerged` marks
  a transcript with fewer far-side ids than that. The log says "speakers
  probably merged", and the notes request tells the notes model one label may
  hold several people. Silent listeners count too, so this is a likelihood.

`ScreenSpeakerNames.match` also gives the one far-side speaker the one other
name on screen when the call had at most one other person, though that name
was always visible.

Once the notes are written, `ScreenSpeakerNames.byElimination` names the last
far-side speaker still unnamed with the last calendar invitee not matched to
a voice, when the invite lists as many other people as the far side has
voices and that speaker said at least 10 words. Wispr Flow names the last
voice the same way. Single-word names count when they stay on screen in at
least a quarter of the snapshots and are no UI word
(`ScreenSpeakerNames.singleNames`, `uiWords`).

## Words follow their track

When the two tracks went as one timeline, `MeetingTranscriber.byTrack` runs
after the owner is marked: a
word heard only on the system track is not the owner's (when the mic is
echo-free, so mic silence means the owner was silent) and goes to the nearest
far-side speaker within 30 s, else to one new far-side id; a word heard
only on the mic is the owner's. MEASURED
2026-11-23 on a 22-minute three-person Meet call: 114 s of far-side speech had
come back as the owner's and 49 s of mic speech as a far-side speaker's. 

## Speaker names from the screen

Call apps show the active speaker's name tag on their tile. VoiceiQ reads those
tags while it records and matches them to the diarized speakers afterwards.

This always runs while a meeting records; it has no setting, and it adds no
time to dictation. It uses Screen Recording when it was granted (the
onboarding asks for it, and it is optional), and the call window's text
through Accessibility, which VoiceiQ already has. Either one is enough. A
meeting never raises a permission prompt (`CGPreflightScreenCaptureAccess`,
`AXIsProcessTrusted`).

1. `MeetingEngine.startRecording` starts a `ScreenNameSampler` with the
   detected call source. Screen snapshots, page reads and the midpoint of
   each speaking burst use the audio host clock. `MeetingClock` subtracts
   pauses so sleep during a break or a wall-clock adjustment cannot shift
   later names against the transcript. Reads spanning a pause are dropped.
   A recording started by hand with no call detected
   reads the frontmost known call app (`ScreenNameSampler.frontCallApp`). A
   chat app (Messages, WhatsApp) counts only when no other call app or
   meeting tab is on screen, and is picked again on every tick. Behind a
   chat app, another call app's window counts only when its title is a
   meeting's ("Zoom Meeting"); without Screen Recording there is no title,
   and the chat app keeps the pick until the call app comes in front. On
   2026-12-03 a Messages window in front of a Meet window was read for a
   whole recording.
   With no call app, the sampler does not run. A browser running several
   instances under one bundle ID (separate profiles) is read in the one
   showing a joined call room (`CallApps.isCallRoom`), else one showing a
   call site's page, the frontmost such (`ScreenNameSampler.callPID`); the
   first instance found was read before, and on 2026-11-28 a probe with four
   Chromes read no names in 102 samples.
   A browser's installed web apps (`CallDetector.webAppPIDs`: Google Meet
   installed as a Chrome app runs as `com.google.Chrome.app.<id>`) are
   instances too, and `frontCallApp` takes a web app's window as its
   browser's. Such a window has no AXTitle or AXDocument (Chrome 158,
   2026-12-07), and its title bar shows the app's name ("Google Meet"). The
   window's top AXGroup still carries the page's title and URL with the
   page's tree closed: `CallWindowText.title` reads that title (then the
   title bar's text), and `CallWindowText.address` that URL
   (`BrowserPages.webAreaURL`, which detection uses too). When something
   plays or captures sound and no call is found, `CallDetector` logs once
   per change what each browser with sound and its web apps' pages showed,
   and which bundle IDs captured and played. The snapshot then
   captures the web app's own window, and the speaking marks below are read
   from its process.
2. With Screen Recording granted, every 3 s the sampler captures one window of the call app or browser
   with ScreenCaptureKit (`SCContentFilter(desktopIndependentWindow:)`, so it
   works when the window is covered). It picks a window whose title names a
   page in `CallApps.meetingPages` first, then a window on screen, then the
   largest. A browser's window title is the page's own ("Owner – Audio
   playing" on vdo.ninja), so with Accessibility the window whose address
   (AXDocument) is a call page counts too, and one showing a joined call
   room wins over the app's other call-site pages, which include chats
   (`CallWindowText.callWindowFrames`, matched to the ScreenCaptureKit window by frame, since the two APIs title a Chrome window differently).
   A browser with no such window gives no image, because its other
   windows are other pages. It never captures the whole display, because other apps' windows
   (a dictation app, a chat, a document) hold names that are not the
   meeting's. When the call app has no window to read, the sample has no
   image. The long side is capped at 2560 px.
3. Vision reads the text of the whole frame and of four overlapping quarters
   (name tags are small). `ScreenSpeakerNames.candidates(in:)` keeps lines that
   look like name tags: two to four capitalised words, or one word followed by
   `-`, `–`, `|` or `(`.
4. The image is dropped as soon as it is read. **No screenshot is ever written
   to disk**, so there is nothing to clean up. Only `(time, names)` samples are
   kept, and `stopRecording` saves them as `screen-names.json` in the meeting
   folder. Snapshots with no names are kept too; they set the base rate.
5. With Accessibility granted, `CallWindowText` also reads the call app's
   windows through the Accessibility API at each sample (in a browser, only
   the window whose front tab is a call page, by its title or document): static text, image
   and group labels (name tags, the participants list), not buttons or menus.
   The walk stops at 2,500 elements or 0.8 s, because each read waits on the
   call app. Electron and Chromium apps are woken first with
   `AccessibilityWaker`. Chrome opens a web page's tree only while
   `AXEnhancedUserInterface` is on (`AXManualAccessibility` opens nothing,
   measured 2026-11-28), and that setting makes it animate window moves. So
   in a Chromium browser the page text is read every 15 s, not every 3 s:
   the sampler switches the setting on, reads 2.5 s later, and switches it
   off again at once, which closes the tree and stops the animation
   (`ScreenNameSampler.whileWebTreeOpen`). For those 2.5 s every window of
   that browser instance animates its moves and resizes, and Chrome builds
   the tree for all its tabs. When something already keeps the setting on
   (VoiceOver, Voice Control, a window manager), the tree is read on every
   tick and the setting is never touched, and a read of it that fails or
   times out skips the pulse. If VoiceiQ quits or crashes inside a pulse, it
   switches the setting off at its next launch (and the next meeting's
   sampler does too). Either permission is enough for sampling to run.
   A chat site's page (WhatsApp, Telegram, Messenger, Discord) is read as
   the call only when the call was detected on a chat site, or not at all,
   and no other call page is open: Accessibility lists only the windows on
   the Space in view, so a call full screen in its own Space would otherwise
   lose to a chat window beside the user.
   Zoom 7.2 exposes each video tile as an `AXTabGroup` described "Name,
   Computer audio unmuted", and the participants list as `AXStaticText`
   rows such as "Name (me)".
6. Lines the call app marks as the user's own ("Priya Raman (me)", Zoom's
   "(Host, me)", Meet's and Teams' "(You)") are kept as `me` on the sample
   (`ScreenSpeakerNames.owner(in:)`).
7. In a joined Google Meet room (meet.google.com with a meeting code) the
   page also says who is speaking. Meet animates the speaker's tile while
   they talk: an equalizer inside it changes its classes about every 100 ms.
   - Once the sampler finds such a room, it keeps `AXEnhancedUserInterface`
     on and starts each tick 1 s after the last one ended, about every 2 s
     (MEASURED 2026-12-03 on the Mac mini) instead of every 3 s. It switches
     the setting off at Stop, when the room closes, when the call moves to
     another browser process, and for the rest of the recording when a
     tick's reads take over 0.6 s on 3 ticks in a row, or a walk of the
     page takes over 0.6 s 3 times in a row. Holding the tree
     open costs Chrome work the whole call; that cut-off bounds it.
   - A busy browser may time out when VoiceiQ switches the setting off.
     After the immediate attempts, the sampler retries on up to three
     ticks per process, even if the call moves to another browser. It
     skips the active Meet hold. Stop and restart cleanup cover every
     outstanding browser, including a single PID saved by older builds.
     If Stop arrives during an accessibility check, the sampler skips
     the new pulse and leaves unfinished retries to Stop cleanup.
     If Chromium applies an in-flight enable after Stop already cleaned
     up, the cancelled sampler tries to switch it off again, up to three
     times 500 ms apart. A timeout on all three leaves the PID for restart.
   - `SpeakingTiles.tiles` finds each tile as the largest subtree holding one
     name tag, so no Meet class names are hard-coded. The user's own tile
     ("(You)") is left out. A subtree over half the page is no tile: with one
     name on the page (a call with one other person, a spotlight view) it is
     the whole window, and the snapshot's active-speaker tag names the voice.
     The tiles are found again every 5th tick and whenever a tile's name tag
     stops showing its name (Meet moved the tiles; that tick counts nothing).
     The walk that finds them also reads the page's text, for the owner
     marker and participant count, as its own sample: one walk, not two.
     The snapshot is read every 3rd tick.
   - Each tick reads every tile's `AXDOMClassList` six times, 110 to 190 ms
     apart, each element with a 0.1 s timeout and each read within 0.25 s (a
     tile not read whole by then is left out of that read). A
     tile is speaking when its look changes at least 3 times: a hover is 2
     changes (in and out), a mute toggle 1. The gaps are uneven because even
     ones alias with a mark that cycles on a fixed period: reads 250 ms apart
     (about 262 ms with the reads) saw the mock's 300 ms cycle on 7 of some
     45 speaking ticks.
   - The tile names and the marked names go into one sample stamped at the
     middle of the reads: names as `names`, marks as `speaking`.
   - When something else already holds the setting on (VoiceOver, an
     Accessibility inspector), the page is read as before and nothing is
     marked.
   - MEASURED 2026-12-03 on the Mac mini, signed build, the Meet mock
     (eval/live-call/meetmock): a speaker was marked on 84 % and 86 % of
     the ticks while someone talked. All three people were named right with
     no wrong name, also with Messages in front of the Meet window. A fourth
     label, one person's first turn split off by diarization, stayed
     unnamed.
8. After transcription, `ScreenSpeakerNames.match(samples:transcript:)` runs
   (also on Retry, from the saved file):
   - A lone word on screen ("Nihal") joins the names when it is in at least
     a quarter of the samples. The first word of a full name seen twice is
     that person and is skipped. A word at most two letters short of such a
     first word ("May" of "Maya") is taken as a cut tag and dropped. A
     shorter start ("Dan" beside "Daniel") stays in `seen` but is never
     given a voice.
   - With one far-side voice and one other name always on screen, that name
     is the voice's, unless a word was dropped or kept as above and the
     participant count doesn't say one other person: "Dan" may be beside
     "Dana Smith".
   - Spellings within 0.8 Levenshtein similarity fold into the most frequent one.
   - When at least 10 samples carry Meet's speaking marks and one of them
     marks someone, only those samples count, with each mark as the
     sample's names and no lag. The owner's own name, UI words and cut tags
     are no one's mark. A gallery shows every name all the time, so the
     marks are the only signal there. Lift is then a name's share against
     how often it is marked while that voice is silent (the user's turns,
     silence, other voices), not against its overall rate: a voice that
     talks most of the call is marked most of the time, and a tile marked
     all the time (an animation, echo) is marked while the voice is silent
     too. A voice with fewer than 2 such samples gets no name from marks. The rest of this list applies unchanged. Snapshots more than
     4 s from any marked sample (before the reader started, after a hold
     ended) are matched on their own as below, for voices and names the
     marks left free. With fewer marked samples, the snapshots count as
     before.
   - For each speaker other than "you", it counts snapshots taken while only
     that speaker talked (1 s lag for the tile switch).
   - A name wins a speaker when it is in ≥50 % of those snapshots, ≥1.5× its
     overall rate, and ≥2 snapshots. Pairs are assigned greedily by
     lift × count; a name goes to one speaker only.
   - The 30 most frequent names go to `ScreenNames.seen`.
   - "you" is named only from the owner marker, when one name carries it in
     at least two samples. Active-speaker views never show the user their own
     tile, so a name on screen while the user talks is someone else's.
   The result is stored as `MeetingMeta.screenNames`.
9. The notes prompt labels matched speakers with their screen name and lists
   `seen`; the notes model returns `participants`, the people among them.

Name shown for a speaker (`MeetingMeta.displayName`): the name the user typed,
then the screen match (with the names from voices below), then the notes
model's suggestion, then "Speaker N".
`MeetingMeta.knownNames` lists every name from those sources for Assign speakers.

Limits: outside a Meet room, a gallery view with every tile always visible
gives no signal (a name that is always on screen has no lift); banners
covering a tag lose it; the owner is named only when the call app marks their
tile or row. In Meet, the speaking reader is measured only on the mock
(eval/live-call/meetmock): its Chrome cost on a large real call and Meet's
real tile layouts are unmeasured, and an Accessibility tool that holds the
page tree open (VoiceOver, an inspector) turns the reader off.

In a gallery view the names come from the notes request instead. Its
`speakers` answer names a voice that introduces itself, that others address
by one name in two or more turns, or that answers in the very next turn after
someone addresses a calendar invitee or on-screen name ("Sarah, you first.").
Then `ScreenSpeakerNames.byElimination` gives the last unnamed voice the last
unmatched invitee.

`ScreenSpeakerNames.byAddress` makes the answer-after-address naming before
the notes request, and only for a name the call window shows. An invitee who
did not come can still be addressed, and the person who answers is then
someone else ("Rahul, how did the test go?" answered by Grace while Rahul is
away). Counting voices against invitees cannot rule that out, since a guest
can take an absent invitee's place, so with no names in the window (a Slack
huddle, a phone call) nobody is named this way. A one-word tile ("Sara")
vouches only for the one person it can be. An answer about someone else
("He's on mute") names nobody, and a voice that answered two names, or a name
two voices answered, is nobody's. Voices already known, the window's and the
user's, count among those who answered.

## Review voices on the Mac

Choose **Meetings > Review voices** to see speakers across all folders.
Each row shows one meeting and speaker. Known names come first, followed
by other labels and unnamed speakers. **Suggested** means you haven't
confirmed the name. A voice with less than five seconds of speech can
have a name in that meeting but won't teach VoiceiQ to recognize it.

Press Play to hear up to eight seconds from a timed turn. VoiceiQ reads
the recording only when you ask. A meeting without local audio still
lets you edit the name. Select the name or **Name speaker**, then choose
or type a name. **Reset** removes your edit and restores any suggestion.
A name containing only spaces or line breaks counts as blank. The row
keeps its suggestion and offers no reset.

Changing a name edits only that meeting. To fix a wrong match, correct
the example that taught VoiceiQ the name. Correcting a voice suggestion
also suspends the old name until you confirm it in a later meeting.
Existing transcripts in other meetings keep their labels.

## Names from voices

Names from the call window depend on the call app, and names from the
notes model on what was said. A voice does not, so this works for every
meeting: any call app, a browser, a phone call, or a room, on the Mac and
the iPhone, whichever model transcribed it (`SpeakerVoices`).

Accelerate compares each pair of 256-value unit vectors. For distances
up to 0.501, VoiceiQ repeats the sum in its original order. That preserves
ties, naming thresholds and learning margins even when the vector sum
rounds differently. The largest distance that can affect learning is 0.5.

- **Each speaker's voice.** After transcription, `SpeakerVoices.keep` runs
  the on-device speaker model (pyannote community-1) and saves each
  transcript speaker's voice in the meeting's `speaker-voices.json`: a
  256-number mean embedding, how long they talked, and the WeSpeaker model
  version. It reads only the finished transcript's speakers and turn times,
  so it works on any
  transcription model's output. On a call, the far side's voices come from
  the run that split the far side, and the owner's from a run over the mic
  when it is echo-free. A call whose transcript has no far-side turn with
  times runs no model over the far track. A room recording (no far side: the iPhone, or a Mac
  recording with no call) gets a run over the whole recording, and each of
  the transcript's speakers takes the voices of the model's clusters whose
  stretches its turns overlap most. Runs are cached beside the audio
  (`transcribe-mic-speakers-v2.json`, `transcribe-room-speakers-v2.json`).
  Without the model, or when it fails, the meeting has no voices and is
  named as before. The model downloads for the first meeting that needs it;
  on an iPhone on cellular data the download asks first, once, and a
  meeting processed before the answer has no voices.
- **Voice compatibility.** `modelVersion` identifies the embedding model in
  both the track cache and the saved voice that syncs with the meeting.
  Missing tags mean the original WeSpeaker export (`wespeaker@df2625ac79a7ac6b65ad868fee6d80f320da4232`).
  Reading those meetings leaves their sync digest unchanged. VoiceiQ ignores
  incompatible voices when it suggests names, finds the owner, or learns.
  When changing the embedding model, update `VoiceEmbeddingModel.current`
  and rebuild the track caches and voices on the device that has the audio.
  A change to speaker separation alone does not require a new voice version.
- **Known voices.** `KnownVoices` replays every meeting on the device,
  oldest first, each time it is needed (after Transcripted,
  r3dbars/transcripted), off the main actor. `MeetingStore.listWithFolders()`
  keeps each meeting's folder with its metadata so loading the voices needs
  one directory listing. Each person has a learned average voice and the
  voices the user named them in (up to 8, newest first); a voice matches by
  the nearest of these. Nothing is kept apart from the meetings: renaming,
  clearing a name or deleting the meeting changes what is known. The
  owner's voice is the mean of their mic voice on the last 8 calls.
  - A name the user typed (Assign speakers, either device) keeps that
    meeting's voice and moves the average 15 % toward it.
  - In a person's first meeting, a name from the call window or the
    calendar (a clue) starts them, when the voice sounds like nobody known
    (within 0.3). Day one needs no typing.
  - After that, any speaker whose voice is rock-solid one person's moves
    that person's average: 15 % within 0.2 and 0.3 clear of the next
    person, 5 % within 0.3 and 0.2 clear. Typing is not needed for this.
  - Anything unsure moves nothing (the voice freezes): a voice near two
    people, one not close enough, a clue or voice name for someone else, or
    the owner's own voice leaking into the call.
  - Each person learns from one speaker per meeting: the one the user
    typed, else the closest match. Matches are judged against the voices
    as they were before that meeting.
  - A typed name whose voice is far from a voice learned only from clues
    starts that person again from the typed voice, so a wrong clue doesn't
    linger. The newest typed spelling is the person's name.
- **Probation.** When the user types a different name over a voice name,
  that person's voice names nobody and learns nothing until the user names
  them again in a later meeting, on a speaker with a usable voice; their
  voice then starts again from that one (`ScreenNames.Match.byVoice`).

MEASURED 2026-12-08 (`eval/meetings/learning.py`, AMI clusters clean,
through Opus 16 kbps and through 8 kHz G.711, 21 meetings per sequence
named only by clues and voice): 344 right, 0 wrong, 112 unnamed with
learning, against 322 right and 134 unnamed with voices frozen; no update
reached the wrong person, and no two people came within 0.3.
- **Suggested until confirmed.** Every name the user didn't type (screen,
  calendar, voice, or the notes model) shows as a suggestion with its
  reason: on the Mac in Assign speakers, with Confirm and "Other name…"
  (the speaker's name list, whose field takes any typed name); on the
  iPhone above the speaker's name list, where choosing the name confirms
  it and the search field above takes any other name ("Use “…”"). Confirming types the name. The transcript and notes use the
  suggested name, so nobody needs to confirm anything for names to appear.
- **Naming.** After the screen match and `byAddress`, `SpeakerVoices.named`
  gives an unnamed speaker with at least 5 s of speech the known name whose
  voice is within 0.3 of theirs and at least 0.1 nearer than any other
  known name, when that name is on no other speaker; each name goes to one
  speaker. It is stored with the screen matches (reason "Sounds like
  <name> from an earlier meeting"), so the notes request, `byElimination`
  and the transcript use it like a name read off the screen.
- **The owner in a room.** In a room recording (no call), a speaker within
  0.3 of the owner's voice, and 0.1 nearer than any other speaker, becomes
  "you"; the others keep their numbers, so a name typed for Speaker 2
  before a retry stays on that person, even when the list then starts at
  Speaker 2 (`SpeakerVoices.findingOwner`). That speaker's voice is not
  saved, so only call mics ever teach the owner's voice. A call never goes
  through this, even when the owner said nothing: the far side holds only
  other people.
- **The owner on a call.** The mic's run happens only when the mic is
  echo-free and the owner spoke at least 5 s. If it fails, the far side's
  voices are still kept, with the owner's voice saved before.
- **No model.** When the model can't be had for a meeting (the cellular
  alert declined, a download cancelled), that meeting stops waiting and
  asking for it at once and goes on without voices.
- **Sync.** The voices travel with the meeting (`SyncedMeeting.voices`), so a
  speaker named on the iPhone is known on the Mac and the other way round.
  A copy sent by a build without voices leaves the device's own in place,
  and they don't count as an edit made here: the next copy from that
  device is taken too, and this device's voices go up with its own next
  change. A voices file that can't be read holds the meeting back from
  upload, as any other unreadable file does.

MEASURED 2026-12-08 (`eval/meetings/voices.py` over DiarizeProbe's clusters
of AMI ES2004a-d, the same four people in four meetings, each as a far side
and as a room, and IS1009a and TS3003a, eight other people): one person's
voices in different meetings were 0.03 to 0.42 apart (median 0.10), two
people's at least 0.58. Naming each meeting's speakers from each other
meeting's at 0.3 and 0.1 gave 86 right names, 0 wrong and 4 unnamed. Not
measured: a laptop's room mic against a headset (AMI's rooms here are its
headsets summed), and how many people a user names before two of them sound
alike.

## The notes request

`MeetingNotesPrompt.build` writes the request; its rules and sources are in
docs/design/meeting-prompt-rulebook.md.

Rules added 2026-11-26 after a Fable judge scored the notes
([activities/2026-11-26-meeting-notes-quality.md](../activities/2026-11-26-meeting-notes-quality.md)):

- Every task with an owner goes in `actions`, one entry per task, even when a
  section covers its topic. A decision someone will make later is their
  action; a next step the whole group agreed to is an action with no owner.
- The speaker who says "I'll" owns the task, by name, never by role. A task
  keeps only its own spoken deadline.
- `notes` keeps every problem or concern someone raised and nothing nobody
  said. A call of a few minutes gets a short summary and only the sections
  that add something.
- When the notes come back with no action items but the transcript has a
  line with "I'll", "I will", "I can" or "I'm going to", the request is sent
  once more with those lines quoted (`MeetingNotesPrompt.missingActions`).
- When `byElimination` names a far-side voice the notes left unnamed, the
  notes are written once more with that name (`MeetingEngine.writeNotes`), so
  the voice's tasks carry it.

**Reverted 2026-12-01 (0.9.0):** `MeetingNotesPrompt.swift` and the planning
type's "Risks" description are back to v0.8.0's, so the rules from 2026-11-29
and 2026-11-30 below are not in the app. The list above is what the app does. In a blind sitting against v0.8.0, main
wrote a non-task action in 2 of 6 AMI runs against 0 of 6
([activities/2026-11-30-ami-retry-hedge.md](../activities/2026-11-30-ami-retry-hedge.md)).
They stay listed as the record for 0.10.0.

**Restored 2026-12-03 (release after 0.10.0):** the Risks rule (and the planning type's
"Risks" description), the credit rule, and the guessed-answer rule below are
back in the app, on top of v0.8.0's retry text, which stays unchanged, and
v0.8.0's actions bullet with two added clauses (below). So is the pointed-back deadline rule: when a speaker points
back to a time just said ("send it Friday and I'll sign off then"), both
tasks get that time. The group-step and retry rules stay reverted. Also new: a person asked to do a
task by name ("Priya, can you send the invoice?") owns it under that name,
even when no speaker label is named for them.
Also added to the actions bullet: work handed out to named people or roles
for after the meeting ("Maya, you'll take the budget, and design does the
mockups") is one action per part, alongside any separate group step, owned
by that person, or null with the role in the text when only a role was named;
an ongoing reminder with no concrete task to finish ("keep an eye on the
shared folder") is not an action; and the recap rule's "named person" also
covers a named role.

Rules added 2026-11-29 after the AMI baseline
([activities/2026-11-29-ami-baseline-notes-prompt.md](../activities/2026-11-29-ami-baseline-notes-prompt.md)):

- A risk is only something that might go wrong. A price, cost, budget or
  target that was only stated sits with its goal or scope, or in `notes`,
  not under "Risks"; a doubt or problem someone stated about it ("we are over
  budget") stays a risk.
- A question or concern is credited only to the person whose own line
  raises it, never to someone who only answered it.

Rules added 2026-11-30 after the 0.9.0 cut's AMI runs
([activities/2026-11-30-ami-retry-hedge.md](../activities/2026-11-30-ami-retry-hedge.md)):

- When the no-action retry quotes a group line, it also says that the group
  step's text names the work when the meeting said it (else keeps the
  speaker's words, never invented), and that agreeing to meet again adds no
  action, while arranging that meeting or work to finish before it still
  does, and a remark that commits nobody adds none. A
  retry that quotes only "I'll" lines is unchanged.
- A detail confirmed only by a guessed answer ("I'd guess so") stays a guess
  unless someone confirms it plainly; the rest of the statement stays as
  said, and a hedged yes to a request is still an action.

Fixes from 2026-10-29:

- **Output language.** The request always names one
  (`MeetingNotesPrompt.outputLanguage`): the language picked in Settings →
  Dictation (`dictationLanguage`), English when it is English or Detect.
  Another language is used only when the transcript has at least 150 words
  (by word boundaries, so Chinese and Japanese count too)
  and `NLLanguageRecognizer` is at least 90 % sure of it. The model never
  chooses: an all-English meeting came back in Hindi once (2026-10-29), and
  an English AMI meeting got a Portuguese title (2026-11-28), each time when
  the recognizer was unsure and the request left the language open. The
  setting is the one dictation uses, so picking Spanish for dictation also
  writes a short English meeting's notes in Spanish. Detect gives English
  notes unless the transcript is clearly another language: a romanized Hindi
  (Hinglish) or code-mixed meeting usually scores below 90 % and gets
  English notes; one in Devanagari or Tamil script does not.
- **The owner by name.** Notes are shared, so the owner is never "You" in
  them. The owner's label is, in order: the name typed for that meeting, the
  owner marker on screen, **Your name in meeting notes** in Settings →
  Dictation (`SettingsStore.meetingOwnerName`, key `meetingOwnerName`; the Mac
  defaults to the account's full name), else "Note owner". The rules forbid
  "you" for any participant.
- **One spelling per name and term.** The request carries the user's
  Dictionary (vocabulary and spellings) and custom writing rules, as a
  dictation does. The model fills a leading `glossary` field first: one entry per
  person, product and term, with every transcript spelling that means it
  (`"Nitin": ["Nithin", "Lithin", "Nathan"]`). Every other field uses those
  spellings. `MeetingNotes` ignores the field when decoding.
- **Dictionary spellings in the transcript.** The meeting request carries no
  Dictionary keyterms, so the transcript is heard verbatim.
  The Dictionary's wrong → right spellings (`ReplacementEngine`) are then
  applied to every segment before it is saved
  (`MeetingEngine.corrected`), as they are to a dictation, so the saved
  transcript, the notes and the chat all read the corrected words. Speakers
  and timestamps are unchanged.
- **No delete while busy.** A meeting that is recording, transcribing or
  writing notes can't be deleted, on the Mac (the More menu and the row's ⋯
  menu disable Delete…)
  or on iPhone (no swipe to delete), so its AssemblyAI calls never run on with
  nowhere to save.

## Renaming a meeting

A meeting's title comes from its notes (the notes model writes one), else
the calendar event, else its start time. **Rename…** in the Mac's `…` menu or a row's ⋯ menu (disabled while the
meeting is busy),
or Rename on a swipe right on a note's row or Rename… in an open note's
More menu on iPhone and iPad, sets the user's own
title (`MeetingStore.renameMeeting(id:title:)`, kept in
`MeetingMeta.userTitle`). It wins over the notes' title everywhere
(`MeetingMeta.shownTitle(notes:)`): the list, the detail, Export, and
agent access (`list_meetings` and `get_meeting`, whose search matches it
too). Redo notes writes its new title into `MeetingMeta.title` and leaves
`userTitle` alone. Renaming to an empty title puts the notes' title back.
Rename is unavailable while the meeting is recording or being written up,
like the rest of the menu. The title goes to iCloud with the meeting, like
a renamed speaker.

## Copy prompt for an AI agent

With coding-agent access on (Settings › Advanced › Coding agents,
[AGENT_ACCESS.md](AGENT_ACCESS.md)), the Mac's Export menu has **Copy prompt
for an AI agent**. It copies a short prompt (`AgentAPI.meetingPrompt`) that
names the meeting, tells the agent to read it with `get_meeting` and the
meeting's id (its UUID, as `list_meetings` gives it), and to search with
`list_meetings` and a query. The prompt says to turn access on if the agent
has no VoiceiQ tools. With access off, the item is not shown.

## Microphone off

A denied or restricted microphone records silence, so a meeting would hold
the far side alone, with nothing said by You, and nothing would say why.
On the Mac, `MeetingEngine.startRecording` checks the grant first
(`MicrophoneAccess.pressBlocker`, the check a dictation press uses) and starts
nothing: no meeting is saved. Every start goes through it: Option-M, Record
in Meetings, Record on the call offer, and Join and Record from the card or
the menu. The pill shows "Microphone access is off — re-enable it in System
Settings → Privacy & Security" with the error sound, the menu bar icon asks
for attention, and System Settings opens at Microphone, as for a refused
dictation. Record on the offer closes the offer, and the same call is not
offered again. Join and Record doesn't open the call either, so System
Settings stays in front; once the microphone is on, Join and Record records
and joins. Not yet asked still
starts, so macOS shows its prompt. On iPhone and iPad, Record checks the
grant before it starts (`AppModel.startMeeting`) and shows the setup banner
instead.

## Other side not heard

When macOS does not allow VoiceiQ to record system audio, the tap still
writes `system.caf`, but every sample is zero; a tap that misses the call's
sound for another reason writes noise near −84 dBFS (the live-call probe's m2
and m3, 2026-11-28). On the Mac, a meeting that
call detection started (it has a `source`), that lasted over a minute and
whose `system.caf` is quiet throughout (no sample above about −72 dBFS) shows
a warning under its title. An all-zero track says "VoiceiQ couldn't hear the
other people on this call. Check System Settings > Privacy & Security >
Screen & System Audio Recording." with **Open System Settings**
(`Privacy_ScreenCapture`). A track of noise was recorded with the permission,
so it says "They may have been muted the whole time, or the call's volume was
too low to record." instead. Not −60 dBFS: a Meet call's speech peaked near
there (`TrackAudio.gain`). `SilentSystemAudio.check` reads the track off
the main thread and stops at the first sample above that level, so only a
quiet track is read to its end. A recording started by hand is not checked,
because a tap of all system audio is silent too when nothing plays; nor is
a meeting with no audio on this Mac (synced or imported). No permission is
queried.

## Editing the transcript

A finished meeting's transcript can be corrected one line at a time; a
turn under one speaker heading can hold several lines, each edited on its
own. On the Mac, right-click a spoken word and choose **Fix spelling…**.
Switching to another occurrence clears the draft, selects **Add to Dictionary**
again and starts a new count for that word.
Pick one of up to three suggestions from your Dictionary and saved speaker
names, or type the spelling. Save fixes the clicked occurrence and adds
the heard form to the Dictionary. If the pair already exists, or you only
want to change this spot, clear **Add to Dictionary**. You can then use
**Undo** above the transcript. The count covers other local meetings with
the same whole word, regardless of case. Those meetings stay unchanged.

To change a whole line on the Mac, right-click it in the transcript column:
**Edit** opens a field above the transcript with the line's words (Return
or Save keeps them, Escape or Cancel leaves them), and **Delete…** asks
first, as deleting a meeting does. On iPhone, touch and hold a line in the
note's Transcript card, which also shows one heading per turn: **Edit** opens a sheet with the words, and
**Delete** removes the line at once. Neither is
offered while the meeting is recording, transcribing or writing notes,
since a redo then would write over the change.

- The speaker and times of the line stay as they were, and every other
  line is untouched. `MeetingStore.editTranscriptSegment(_:text:meeting:)`
  and `deleteTranscriptSegment(_:meeting:)` name the line by
  `TranscriptSegment.id`, which stays the same when other lines are edited
  or deleted and when the line's own words change.
- Deleting a speaker's last line also forgets them in that meeting: their
  voice print (`speaker-voices.json`), the name typed for them and the name
  read from the call screen or calendar go, so `KnownVoices` no longer
  learns from them. Deleting the meeting forgets every voice in it. Until a line is edited
  its id is a hash of its content, so no id is written for it and
  transcripts saved before editing existed are unchanged on disk and in
  sync. An edited line, or an exact repeat of an earlier line (a second
  "Yeah." with no times), keeps its id in `transcript.json` (`savedID`).
- The notes are not written again. **Redo notes** (Mac: the `…` menu;
  iPhone: Redo → Notes) writes them from the edited transcript.
- Everything that reads the transcript reads the edited words: the
  transcript views and their search, Export, questions about the meeting,
  Redo notes, and agent access (`AgentLibrary`'s meeting and search).
- An edit is a meeting change like a renamed speaker: it goes up to iCloud
  and the other device takes it
  ([Sync through iCloud](#sync-through-icloud)). **Redo transcript and
  notes** hears the meeting again and replaces the edited transcript.

## Redo and progress

- **Redo notes** writes the notes again from the saved transcript.
- **Redo transcript and notes** (`MeetingEngine.retry(id:fresh: true)`) drops
  the cached words (`transcribe-*`, and `local-words-*` and `speakers-*` from
  builds before 2026-11-10) and hears
  the whole meeting again. **Retry** after a
  failure keeps compatible finished windows.
- Redo and Retry transcribe from the saved tracks with AssemblyAI STT-3.7.
  A Retry after a notes-only failure rewrites only the notes (`MeetingMeta.failedStep`). `mic.caf` and
  `system.caf` stay until the meeting is deleted; the audio retention setting
  applies to dictations only.
- A meeting still recording, transcribing or writing notes when VoiceiQ quit
  or crashed fails at the next launch with a reason that names the cut-off
  step and a **Retry** button in its banner (also in the `…` menu). A cut-off
  recording takes its length from the longer of `mic.caf` and `system.caf`,
  since only Stop records it. A failed meeting that builds before 0.8.0
  recovered with a length of 0 ("0 s") gets the same repair at the next
  launch. A done one is repaired after meeting sync's first fetch of the
  launch, once its iCloud copy has been read by id and applied, and the new
  length syncs. Repaired before that, it would count as an edit here and win
  over another device's newer edit. A failed read leaves it for the next
  fetch; with sync off or signed out of iCloud it is not repaired.
- `MeetingEngine.processing` maps each meeting being processed to its step
  (`.transcribing` or `.summarizing`). The Mac header shows a spinner with
  "Transcribing" or "Making notes" while old notes stay on screen; iOS shows
  the same step as a card above the notes.

## Play and Download

Every meeting and dictation detail plays from the same playback bar
(`MeetingPlaybackBar`, [below](#meeting-waveforms)) and has Download. On the
Mac the bar sits under the header; on a meeting it is above both the notes and
the transcript, so it keeps playing in any layout. On iPhone it is in the
dictation's Recording section and the note's Audio section
(`RecordingAudioControls.swift`). Download is in the Mac header
(`RecordingAudioButtons.swift`) and under the bar on iPhone. Both are
unavailable when the audio is not on the device: a dictation synced from the
other device or removed by audio retention, or a meeting still recording. On
the Mac the bar is hidden and Download is disabled. On iPhone both are hidden
and a line says the audio isn't on this device. Redo transcript and notes is
disabled the same way.

`RecordedAudio` (VoiceIQCore, `Support/RecordedAudio.swift`) makes one AAC
`.m4a` per recording in its folder's `playback/` folder, and the playback bar
and Download both use it. Deleting the recording, or its audio by retention or "never keep audio",
removes the copy too; copies 0.7.1 (75) left in the temporary folder are
deleted at launch. A
dictation is its `audio.caf`. A meeting is `mic.caf` and `system.caf` mixed
as `CallAudio.samples` hears them: each track levelled to about -20 dBFS and
the raw mic ducked while the far side talks. It never reads or writes
`mic-aec.caf`, so it can run while the transcriber is echo-cancelling.
`RecordingPlayer` plays the file; on iPhone, outside a voice session, it takes
a `.playback` session so the silent switch does not mute it. Download on the
Mac copies the file to Downloads and shows the export message; on iPhone it
is a share sheet, so Save to Files keeps it.

## Meeting waveforms

`MeetingWaveform.swift` (VoiceIQCore) draws both waveforms in the shared
design tokens (`VQ.Colors`, [redesign spec](design/redesign-2026-11.md)). Each
app passes a `WaveformStyle` with only its type scale: `.voiceIQ` on the Mac
(`MeetingRecordingStatus.swift`) and `.theme` on iPhone (`MeetingsView.swift`).
Bars above the centre line are you and bars below are the call. Live, your side
is `accent` and the call `ink2`; no live waveform draws red. In
playback, played bars are `ink` (you) and `ink2` (the call), unplayed bars are
`faint`, and the centre line is `faint` at half strength. The player is a
capsule: `surface` (raised in dark mode) with a `hairline` ring and the one floating shadow, times at meta size in tabular
figures.

- **While recording**, `LiveMeetingWaveform` reads `MeetingEngine.liveLevels`
  (each track's last buffer RMS, from `SoundClock`) ten times a second. It keeps
  the last 400 readings, with the newest at the right edge, and older ones
  scroll off to the left. It sits in the player's capsule, so the waveform
  keeps its shape when the recording ends (no red dot, 2026-11-29). RMS maps from −60 dBFS (flat) to
  −15 dBFS (full). On the Mac, Mute my mic draws your side as dots on the line,
  and the legend reads Muted. iPhone records the room on its mic alone, so its
  waveform has no call side and draws the room the way dictation draws one
  track (`LiveDictationWaveform`): centred both ways, no line and no red dot,
  silence a small faint dot across the width from the start, fading out at the
  old end and to 35% at the newest. A line divides two
  tracks only.
- **After recording**, `MeetingPlaybackBar` shows, in order: play and pause,
  back 15 seconds, the time, the waveform, the length, and the speed (1×, 1.5×,
  2×, kept across recordings and launches). A dictation uses the same bar with
  its single track drawn as one: bars centred on the middle, both ways, with no
  line (cyron: "Waveform needs to be centred vertically with no underline"),
  read from `audio.caf` the way a meeting's mic track is read. A short
  dictation has fewer 100 ms levels than bars, so each bar blends its two
  nearest levels. Click or drag on the waveform to seek. Bars to
  the left of the playhead are ink and the rest faint. The waveform comes
  from `MeetingLoudness.read`, which takes each track's 100 ms levels
  (`TrackAudio`) with its transcription gain, so a quiet call side draws as tall
  as the mic, and maps them from −50 dBFS (flat) to −10 dBFS (full). Each bar is
  the root mean square of its stretch, so steady talk keeps its shape and a short turn in a long call still shows. An empty `system.caf`, as on iPhone, means
  no call side. The last eight meeting waveforms read are kept, so reopening a
  meeting doesn't read its tracks again; dictations read in milliseconds and
  are not kept. Choosing another recording stops a read in progress. With
  VoiceOver, swiping up or down on the waveform moves 15 seconds, or a tenth
  of a recording shorter than 150 seconds, and never less than a second. Seeking waits until the length is known. On iPhone, a drag scrubs
  only once it has moved sideways, so a vertical swipe over the waveform still
  scrolls the note. `RecordingPlayer` pauses, resumes, seeks and sets the rate. On iPhone, an audio interruption (a call, Siri) leaves it paused, so Play resumes from the same place; pressed while the call still holds the audio, it stays paused.

## The pill in screen shares

The red ring marks a meeting recording. Inside it, the meter shows your mic above the line and the call below, or a slashed mic when muted.
Hover to see the recording clock and controls. When you share
your whole screen, the other people would see it. **Hide pill from screen
sharing** in Settings → Dictation (`SettingsStore.hidePillFromScreenSharing`,
key `hidePillFromScreenSharing`, default on) keeps it out of other apps'
captures. You still see it on your Mac.

`PillHUDController` sets the panel's `sharingType` to `.none` (off:
`.readOnly`). The setting applies to every pill state, not only meetings.
Apple calls `sharingType` a legacy value and gives no guarantee that capture
apps honour it. Reports from macOS 15.4 said ScreenCaptureKit captured such
windows. On macOS 26.6.2 (2026-10-27), a ScreenCaptureKit display stream and
screenshot from another process left the pill out. Zoom, Meet and Teams
were not tested directly. A camera pointed at the screen, or a
mirrored or AirPlay display, still shows the pill.

## Meetings window

`App/Sources/Windows/`:

| File | Shows |
| --- | --- |
| `MeetingsView.swift` | Record button (with Mute my mic and Discard under it while recording) and folder menu above the list, the list with a heading row per day (Today, Yesterday, then the date; rows, not Sections, because macOS pins the top Section's header with a rule under it) with each row's start time, length and call app (or the app it was imported from), the empty pane's Record button, each row's folders, the detail header (the folder menu ([Folders](#folders)), or the title while the transcript fills the pane, since the notes open with it; progress while transcribing or making notes, Update notes after a speaker is renamed, Download audio (`RecordingAudioButtons.swift`), Export menu with Copy prompt for an AI agent, `…` menu with Rename / Redo notes / Redo transcript and notes / Retry / Delete, transcript toggle), a failed meeting's banner with its reason and Retry, the playback bar under it ([Meeting waveforms](#meeting-waveforms)), the warning on a call whose other side was not heard, the export message |
| `MeetingNotesColumn.swift` | Title, then the day, start time and length (`MeetingMeta.whenText`; the iPhone shows the same line), and everyone heard (the note owner first, each with a dot in their transcript colour), the live waveform card while it records (`MeetingRecordingStatus.swift`), Summary, the meeting type's sections, Decisions, Action items as open circles ("Owner: task"), Notes, then the meeting's questions and answers (`MeetingChatView.swift`, which also has the question box `MeetingsView.swift` puts under both columns) |
| `MeetingTranscriptColumn.swift` | The transcript in one `NSTextView`: one heading per turn (`MeetingSpeaker.turns`: lines in a row by the same speaker) with the name in its own colour (`SpeakerPalette`) and the turn's start time beside it, search that filters and highlights, Edit and Delete… on each line's right-click menu and the edit field above the transcript ([Editing the transcript](#editing-the-transcript)) |
| `AssignSpeakersView.swift` | One card per speaker: name, a suggested name's reason with Other name… and Confirm, a sample line, shuffle (next line), play (that line's audio) |

In Assign speakers, clicking a name lists `knownNames`, a field for another
name, and Reset when the user typed one. The notes keep the names they were
written with (`MeetingMeta.notesSpeakerNames`). When a name is set, changed
or cleared after that (`namesChangedSinceNotes`), the header shows **Update
notes**, which runs `MeetingEngine.regenerateNotes` with the typed names. A
name typed while the notes are written is kept and shows the button again. Play uses `mic-aec.caf` (else
`mic.caf`) for "you". For anyone else, `PlaybackTracks` chooses `system.caf`
when at least half the windows across their timed lines contain system sound.
It uses the transcription test, including recovered quiet voices but excluding
padding. Outside calls, a recovered quiet system window counts only when
the mic has no speech there. The mic check uses pitch and an estimate of
background noise so a digital mute doesn't turn steady room noise into a
competing speaker. Otherwise it plays `mic.caf`. A turn timed
before the recording's start counts from 0. Each 100 ms window that overlaps
the turn counts, even for a line from 1.02 to 1.08 seconds. A turn that ends
on a window boundary skips the next window. Playback adds 0.2 seconds on
each side, then schedules only those audio frames within the recording. Review voices
plays its saved clip without that padding. A change of audio route stops
the current sample. Turns entirely before the recording don't play.
So on any call the other people play from the system track, even when the
owner never spoke or listened on headphones, and in a room everyone plays
from the mic. The view reads the system track (and the mic if it finds
quiet system speech) once per meeting, off the main
thread, and works out each speaker's track from the transcript it shows, so a
redo that renumbers speakers never plays a line from tracks worked out for
other speakers. Picking another meeting closes Assign speakers. If the old
read finishes after cancellation, `PlaybackTracks.load` discards its result
on the main actor before it can replace the new tracks. A line plays from the turn's start to
its end, through `AVAudioPlayer`. A suggested name's reason shows in full on
its own lines, above Other name… and Confirm.

## Folders

Folders file meetings like tags: a meeting can be in several, and deleting a
folder never deletes a meeting. The Mac and the iPhone use the same model and
menus (`MeetingFolderModel`, `MeetingFolderToggles`, `MeetingFolderFilterItems`
and `meetingFolderEditing` in `VoiceIQCore/Sources/MeetingEngine/MeetingFolderViews.swift`):

- **Show one folder.** The menu above the list (Mac) or the folder button in
  the toolbar (iPhone and iPad) picks All meetings or one folder, and makes,
  renames, or deletes the folder shown. Deleting asks first and says the
  meetings stay.
- **File a meeting.** The folder line under the meeting's title (Mac), the
  folder button on an open note (iPhone and iPad), or the row's ⋯ menu (Mac;
  a right-click shows the same menu) lists every folder with a check mark, then New Folder…, which
  makes the folder and files the meeting in it. On iPhone and iPad a swipe
  right on a row offers Folders, which opens the same list as a sheet
  (`MeetingFolderPicker`). Filing works while a meeting is still being
  transcribed. Imported meetings (Granola) start in no folder.
- **See a meeting's folders.** Each row and each open meeting shows its
  folders by name.

The store API (`MeetingFolders.swift`, an extension on `MeetingStore`):
`folders()`, `createFolder(named:)` (returns the existing folder when the name
matches in any case, so an import run twice files into the same folders),
`renameFolder(_:to:)`, `deleteFolder(_:)`, `folderIDs(of:)`,
`setFolderIDs(_:for:)` and `setMeeting(_:inFolder:_:)`. An importer creates its
meetings first, then calls `createFolder(named:)` and `setFolderIDs(_:for:)`.

On disk:

- `meetings/folders.json` holds the list (`MeetingFoldersSnapshot`): each
  folder's id, name, and creation and edit times; when each deleted folder was
  deleted (kept 180 days, as the dictionary keeps its deletions); and
  `aliases`, folders that became another (below).
- `meetings/<meeting>/folder-ids.json` holds the ids of the folders the meeting
  is in, apart from `meta.json`, so the engine's saves of a meeting it is
  transcribing never drop a folder chosen meanwhile. No file means no folder.
  A deleted folder's id stays in the file and is skipped: removing it would
  send every meeting in it to iCloud again.

Two folders with one name (any case), made apart on two devices or by a
rename, become the older one. The newer id goes in `aliases`, and meetings
filed in it count as filed in the survivor, so none has to be written or sent
again.

## Asking about a meeting

Once a meeting has a transcript, a question box sits along its bottom
(macOS: under both columns, so it stays while the transcript is open; in a
narrow window, sending switches back to the notes, where the answers are
listed after the Notes section. iOS: pinned to the bottom of the note, with
the answers after the notes). A question
goes to the writing model on AssemblyAI's LLM Gateway (`gpt-6-luna` unless
Settings → Advanced → Writing model names another).
`MeetingChat` builds the request:

- **System prompt.** Short answering rules, then the meeting as
  `MeetingStore.markdown(id:parts: .both)` builds it for Export: notes above
  the transcript, with speaker names and times. It is rebuilt for each
  question, so renamed speakers and redone notes are used from the next one.
- **Turns.** Every earlier question and answer, in order, then the new
  question. The model sees its own earlier answers, so follow-ups work.

It is sent with `AssemblyAIClient.chat` (`v1/chat/completions`). A model
with prompt caching reuses the repeated prefix; nothing extra is sent.

Each answered question is saved with its answer, time and model in
`chat.json` in the meeting's folder (`MeetingStore.loadChat` /
`save(chat:id:)`), and the chat is there when the meeting is opened again. A
question that fails is not saved; the chat shows the error with Try again.
`MeetingChatModel.shared` keeps one chat per meeting while the app runs, so
leaving a meeting while a question is out and coming back shows it still
waiting. Usage is booked as Meetings › Meeting chat against the meeting.
Deleting the meeting deletes its chat. With meeting sync on, a chat model
on screen reloads when questions asked on the other device arrive, and an
answer that lands is appended to the chat as it is on disk then, so neither
device's questions are lost.

## Sync through iCloud

Meetings are the same on the Mac and the iPhone, with no setting, like
History and the dictionary. Both Privacy pages list it under what leaves
the device. `MeetingSync`
(VoiceIQCore) works like `HistorySync` (see IOS.md, History sync): one
`Meeting` record per meeting in the `Meetings` zone of the same private
CloudKit database, through `CKSyncEngine`.

- **What goes.** A record's one field, `payload` (Bytes), is a
  `SyncedMeeting` as LZFSE-compressed JSON: `meta.json`, `notes.json`,
  `transcript.json` and `chat.json`. The audio, screen-name snapshots,
  transcription caches and playback files stay on the device that recorded.
  A record holds at most 1 MB; a meeting whose compressed payload is over
  900 KB is logged and stays local (several hours of talk is a few hundred
  KB). A meeting that arrives but cannot be written (a full disk) leaves no
  partial folder; its id waits in `.sync/retry.json` and it is fetched
  again by id when sync starts and after every fetch. An update that
  fails partway waits there too: it is not sent as a local edit, and the
  copy fetched again replaces it whole.
- **When.** A meeting goes up once its status is `done`, and again whenever
  it changes: renamed speakers, redone notes, an edited or deleted
  transcript line, a new question.
  `MeetingStore` posts `.gtMeetingsDidChange` for every write and delete;
  `MeetingSync` compares the meeting's content digest with the one in its
  `cloud.json` (`MeetingCloudState`: digest, the record's system fields,
  and whether it arrived from another device) and queues a save when they
  differ. A meeting being recorded or redone waits until it is done again.
- **Both devices changed it.** A device with no change since it last synced
  takes the other device's copy as it is. A device with its own change keeps
  its notes, transcript and names, adds the questions asked on the other
  device (each once, in the order they were asked), and sends that over the
  copy in iCloud (`MeetingStore.applyFromCloud`). So the device that sends
  last wins the notes and names, and no question is lost.
- **On the other device.** A meeting from another device opens like any
  other: notes, transcript, speaker names, Export and questions all work.
  Play, Download and Redo transcript are unavailable because the audio is not
  there; Redo notes works from the transcript.
- **Deletes.** Deleting a meeting deletes its record in iCloud, and the
  other device removes its copy. Every delete is sent, because a first
  upload may be on its way while a Redo has the meeting unfinished again;
  a record that never went up answers "unknown item", which counts as gone. The id waits in
  `.sync/deletes.json` in the meetings folder until iCloud confirms the
  record gone, so a delete made before sync started (or before the engine
  saved its state) is still sent, and a copy fetched meanwhile does not
  bring the meeting back. A
  delete from another device wins over an edit here that has not gone up
  yet: the queued save is dropped. A save answered with "unknown item" is
  held back (`.sync/held.json`), through edits and relaunches, until a
  fetch that started after it finishes: if that fetch brings the delete,
  the meeting goes; if not (the zone was made again), it goes up as a new
  record. The local meeting and its recording are never removed on that
  answer alone. A note open on the iPhone when it is
  deleted elsewhere closes.
  Retention never deletes meetings.
- **Account changes.** Signing out of iCloud, switching accounts, or a deleted zone removes the meetings that
  came from another device and forgets which local ones were sent.
- **Folders.** The folders a meeting is in travel in its record
  (`SyncedMeeting.folderIDs`; absent for a meeting in none, so meetings filed
  nowhere keep the digest they had and are not sent again). The two-device rule
  above applies: the device that sends last keeps its folders for that
  meeting. The folder list itself syncs through the iCloud key-value store, as
  one value, `meetingFolders.v1` (`MeetingFolderSync`), merged per folder like
  the dictionary: the newer edit wins and a delete wins over older edits. That
  needs no new CloudKit record type, which would need a schema deploy. A build
  older than folders keeps a meeting's folders as it found them but drops them
  when it changes that meeting and sends it.
- The engine's state is `meeting-sync-state.json` next to
  `history-sync-state.json`. The iPhone fetches on every return to the
  foreground. Debug Mac builds have no container entitlement and stay local.

## Export

Export asks for Notes, Transcript, or Notes and transcript, then writes one
Markdown file to `~/Downloads/<title>.md` (`<title> notes.md`,
`<title> transcript.md`; a number is added when the name is taken).
`MeetingStore.markdown(id:parts:)` builds it: notes first, transcript below.
The window shows the saved path with Show in Finder. Nothing is written into
the meeting folder. The menu's Copy section puts the same Markdown for Notes,
Transcript, or Notes and transcript on the clipboard instead. iOS shares the
same Markdown with both parts.

## Save each meeting as Markdown

Mac only, off by default. In Settings › Dictation, the meetings rows, turn on
**Save each meeting as Markdown** and choose a folder (**Choose…** changes
it; turning the switch off stops saving and leaves the files). Each
meeting is then written there as `<title> <yyyy-MM-dd>.md`, with the same
Markdown Export writes for Notes and transcript (notes above the transcript).
A name already taken gets ` 2`, ` 3`, and so on.

- **When.** `MeetingMarkdownFiles.follow` watches `gtMeetingsDidChange`,
  which `MeetingStore` posts after every save. A meeting is written once it
  is done and has notes: when its notes are first saved, and again after
  Redo notes, Redo transcript and notes, Rename…, a renamed speaker, a
  transcript edit, or a change synced from the iPhone. Meetings finished
  before the switch was turned on are written on their next change only.
  Nothing in the recording or transcription path calls it.
- **Your edits win.** `meeting-markdown-files.json` in Application Support
  keeps, per meeting, the file VoiceiQ wrote and the SHA-256 of what it
  wrote. A later change rewrites the file only while it still has that
  hash; a rename moves the file to the new name under the same rule (a
  change of letter case only, too). The name and the text come from one
  reading of the meeting. A file that appears at a new name just before the
  write is kept, and the next number is used. If the ledger cannot be read,
  nothing is written until it can (it is never treated as empty, which would
  give every meeting a second copy). The ledger is written before the file. If you edited, moved or deleted the file, it is left alone and the
  log says so (`meeting Markdown not rewritten`). Choosing a new folder starts
  fresh files there.
- **Never in the way.** Writing runs on its own background queue after the
  meeting is saved. A folder that is gone or not writable logs
  `meeting Markdown could not be saved` and changes nothing else. The log
  names the meeting by its id, never its title or the folder, and the
  folder setting is logged by length only.
- The app is not sandboxed (see `App/VoiceIQ.entitlements`), so the folder
  is kept as a path, without a security-scoped bookmark.

The rule of rewriting only a file that still matches what the app last wrote
comes from [Hex](https://github.com/anomalyco/hex) (MIT), `ee9b069a`
(`src/meeting/notes_file.rs`, `src/meeting/write/markdown.rs`).

## ffmpeg

The app does not use ffmpeg; audio is read and written with AVFoundation.
ffmpeg is a development tool only (for playing test recordings) and is not
bundled.
