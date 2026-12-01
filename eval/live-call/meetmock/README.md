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

1. `python3 site/serve.py 8443` (HTTPS with a self-signed certificate).
2. Start recording in VoiceiQ (Option-M), then open a throwaway Chrome:
   `open -na "Google Chrome" --args --user-data-dir=/tmp/mm-chrome --host-resolver-rules="MAP meet.google.com 127.0.0.1:8443" --ignore-certificate-errors --autoplay-policy=no-user-gesture-required https://meet.google.com/abc-defg-hij`
   The audio starts on load and runs about 95 s.
3. Stop recording after the audio ends, then
   `python3 $REPO/eval/live-call/meetmock/score.py <meeting folder> site/truth.json`.
   It prints each far-side speaker's true name and the name VoiceiQ gave,
   and exits 1 on any wrong name.
