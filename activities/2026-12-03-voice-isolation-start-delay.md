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

## In the app

Signed, notarized build of c5c0831d on the Mac mini, test mode, 5 dictations
each way. Key-down to first buffer, median (min–max):

- Voice isolation off: 121 ms (92–132), every take a warm start.
- Voice isolation on: 1283 ms (1255–1518); `voice processing enabled in`
  1044 ms (995–1190). The first press after launch is the slowest.

0.9.0 logged 1.83–1.92 s. Main is now about 0.6 s faster with no change made
for it: since #201 no raw spare runs while voice processing enables (the
probe's running-raw case cost about 0.65 s), and the start tone plays on the
first audio (#238).

That build still ran the start on the main thread: the pill could not draw
until the mic ran, and menus and Settings froze for about 1.2 s on each
press. `DictationCoordinator` now runs `capture.start` in a detached task,
and a cancel or stop during the start waits for it before stopping the
engine.

Gate on 3fc6f71c (signed build, Mac mini, test mode):

- The pill shows about 90 ms after key-down, dimmed, and lights up at the
  first audio. The status menu opened 185 ms after key-down during a start.
- Voice isolation on, key-down to first buffer: median 1324 ms (takes 2–5:
  1262–1326 ms). The first press after launch took 2182 ms; gate 1's first
  press was also the slowest (1518 ms). Not investigated.
- ⌘Esc about 0.35 s into the start, and a stop tap about 0.56 s in: the start
  finishes, the engine stops at once, the input is idle 2 s later, and the
  next dictation works. After a stop tap during the start the pill shows
  Processing for about 1 s before ending silent.
- Voice isolation off: warm starts at 100–125 ms; the first press after a
  relaunch is cold (465 ms), as before.

## Decision

- Keep the cold start, about 1.3 s from key-down to the first audio. The only way to make it faster is to enable voice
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
