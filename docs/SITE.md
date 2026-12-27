# VoiceiQ landing page

Serve `site/` as a static directory, for example with `python3 -m http.server 8345 --directory site`. There is no build step, analytics, hosting configuration or connection to the app. Without JavaScript both transcripts and native audio controls remain available.

The Mac button points to a specific signed DMG because its filename includes the version. Before sharing a new snapshot, compare the URL in `site/index.html` with the DMG from `gh release view --json assets --jq '.assets[].url'`. The link below the Mac instructions always opens the latest release. For iPhone, verify the VoiceiQ Public group link as described in [Releasing](RELEASING.md). Check the cloud and sync wording against [Privacy](PRIVACY.md).

The three original studio stills were generated with Painter and compressed to WebP. CSS view timelines move the camera and reveal the results on scroll. With reduced motion or without timeline support, each shot stays still. Test both settings at desktop and phone widths. The icon comes from `docs/images/icon.png`; the bundled DM Sans and Newsreader fonts include their OFL licenses.

The examples use fictional dialogue, locally synthesized with Kokoro v1.0 (af_heart and am_michael), and illustrative edited text. When replacing a clip, update its transcript and the 104 waveform heights in `site/demo.js` (equal time slices, standard deviation to the power 0.65 scaled to 3–34 px). Verify keyboard and touch playback, retry after an error, and that playing one clip pauses the other.
