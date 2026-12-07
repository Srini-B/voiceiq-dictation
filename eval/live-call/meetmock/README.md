# Meet mock

A page shaped like Google Meet's call grid that plays three AMI ES2004a
speakers (named Maya Patel, Daniel Okafor and Lena Fischer) and animates the
speaking person's equalizer, as Meet does. It tests VoiceiQ's Meet speaking
reader (`SpeakingTiles`) end to end on a Mac without a real Meet call. Chrome
reaches it as `https://meet.google.com/abc-defg-hij`, so VoiceiQ treats it as
a joined Meet room.

## Build

```sh
cd /tmp && mkdir -p mm && cd mm
curl -fLO https://groups.inf.ed.ac.uk/ami/AMICorpusAnnotations/ami_public_manual_1.6.2.zip
for c in 0 2 3; do curl -fL -o h$c.wav https://groups.inf.ed.ac.uk/ami/AMICorpusMirror/amicorpus/ES2004a/audio/ES2004a.Headset-$c.wav; done
python3 $REPO/eval/live-call/meetmock/build.py ami_public_manual_1.6.2.zip site A=h0.wav C=h2.wav D=h3.wav
cp $REPO/eval/live-call/meetmock/serve.py site/
```

`site/truth.json` lists who speaks when, in seconds of `far.ogg`.

## Run

0. Run only the installed signed VoiceiQ in test mode, never the owner's
   normal setup: a meeting recorded otherwise lands in the real data folder
   and syncs to iCloud. Follow AGENTS.md and docs/DEBUG_LOG.md (Test mode):
   on a shared Mac hold the app lock for the whole run; quit VoiceiQ and
   save its settings (`defaults export io.blue.voiceiq <file>`); turn off
   Markdown export (`defaults delete io.blue.voiceiq meetingMarkdownFolder`);
   set `DebugDisableCloudSync` and `DebugDataFolder`; and launch it, then
   check its menu shows "Sync off (test)" and "Data in <path> (test)" before
   recording. Restore the settings afterwards as that section says.
1. `python3 site/serve.py 8443` (HTTPS with a self-signed certificate).
2. Open a throwaway Chrome. `--no-first-run` skips the Welcome and sign-in
   pages a fresh profile shows first (on 2026-12-03 they took 3 minutes):
   `open -na "Google Chrome" --args --user-data-dir=/tmp/mm-chrome --no-first-run --no-default-browser-check --host-resolver-rules="MAP meet.google.com 127.0.0.1:8443" --ignore-certificate-errors --autoplay-policy=no-user-gesture-required https://meet.google.com/abc-defg-hij`
3. With the Meet window in front, start recording in VoiceiQ (Option-M),
   then reload the page so the audio starts inside the recording. It runs
   about 95 s.
4. Stop recording after the audio ends, then
   `python3 $REPO/eval/live-call/meetmock/score.py <meeting folder> site/truth.json`.
   It prints each far-side speaker's true name and the name VoiceiQ gave,
   and exits 1 on any wrong name, 2 when no far-side speech lines up with
   the truth. It aligns the two clocks on the shift that best matches sound
   on the far track to `truth.json`'s turns, so the first load's audio, a
   chime or a quiet stretch does not move it. A run that names nobody passes vacuously:
   check `right` too, and that the log shows `reading Meet's speaking marks`
   and `speaking 1 of 3` on most ticks while someone talks.

To test Meet as an installed web app, install the page from the throwaway
Chrome's menu (⋮ › Cast, save and share › Install page as app; DevTools'
`PWA.install` needs a manifest, which the mock has none of) and open it from
there. Add `--ignore-certificate-errors-spki-list=<base64 SHA-256 of
cert.pem's public key>` to the Chrome flags: with
`--ignore-certificate-errors` alone the app window shows Chrome's "Your
connection is not private" page (Mac mini, Chrome 158, 2026-12-07). Close
the mock's normal tab so only the app window shows the room.

Keep other call apps (Zoom, Slack, Teams) off screen: a recording started
by hand reads the frontmost one. Chat apps such as Messages no longer win
over the Meet window.

Do not point any Accessibility tool (cua-driver, VoiceOver, an inspector)
at this Chrome. One that leaves AXEnhancedUserInterface on makes VoiceiQ
treat the page tree as that tool's and skip the speaking reader; quit and
relaunch the throwaway Chrome after using one.
