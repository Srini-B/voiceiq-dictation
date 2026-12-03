# 2026-12-03: Voice isolation start delay

## Question

cyron, about the 0.9.0 notice: does a dictation with Voice isolation on take
2 s to start listening? Can the delay be cut? If not, the app should tell
people when they turn the setting on.

## Where the time goes

Measured with a throwaway Swift probe on the Mac mini (input Jump Desktop
Audio, 8 ch, 48 kHz, virtual; no real mic). Each mode ran in 5 fresh
processes; figures are the median (min–max) in ms from the start of the build.

| Stage | Raw | Voice processing |
|---|---|---|
| `inputNode` | 73.5 | 74.1 |
| `setVoiceProcessingEnabled(true)` returns | – | 1083.3 (1051.5–1139.1) |
| `start()` returns | 129.9 | 1138.1 |
| First buffer | 139.7 (134.2–226.0) | 1148.2 (1117.5–1236.2) |

- About 1.0 s of every voice-processing start is `setVoiceProcessingEnabled(true)`
  alone. Every start in a process pays it again (1141, 1225, 1222 and 1167 ms
  for four starts in one process).
- It cannot be done ahead of time. Right after the call, before any prepare
  or start, the input's stream configuration goes from 8 ch to 8+8 ch for
  every client (a raw IOProc read 4.6 MB per 3 s before and 9.2 MB after),
  the same change that emptied meeting mic tracks in #201. From that state,
  prepare, start and the first buffer took only 84 ms.
- A stopped voice-processing engine keeps the device doubled for as long as
  it is retained; `tearDownEngine()` keeps it for 5 s. This is the likely
  cause of #208's "a meeting started within 5 s after such a dictation".
- Recording raw until voice processing is ready does not work with
  AVAudioEngine. A running raw engine stopped delivering while the enable
  call ran, got a configuration change and never restarted. Neither engine
  delivered audio for a median of 826 ms (601–925). A running raw engine also
  slowed the voice-processing start to a median of 1810 ms.
- Building on a background queue works and takes the same time (1157 ms).
- The app's 1.83–1.92 s in #201 is about 0.7 s more than the probe. Not yet
  explained. The 0.9.0 build played the start tone 40 ms after the press,
  while the voice-processing unit was being set up; #238 now plays it on the
  first audio.

## Decision

- Keep the cold start. The only way to make it faster is to enable voice
  processing early, and that changes the input for meetings and other apps.
- Say so and show it:
  - Turning Voice isolation on shows an alert on Mac and iPhone that
    dictation starts a little later. The toggle's description says so as well.
  - On the Mac, the listening pill's waveform stays dimmed until the
    microphone's first audio (`PillModel.micReady`), and VoiceOver reads
    "Starting the microphone". The start tone already waits for the first audio (#238).
    The iPhone already shows recording only once audio flows.
- `AudioCaptureEngine` logs `voice processing enabled in …ms`, so the app's
  own logs show the split.

## Not done

- iPhone: not measured. No iPhone is connected to the Mac mini.
- Real built-in microphone and Bluetooth: not measured; the Mac mini has
  neither. The AirPods idle-prepare question is #260.
