# Dictation on multi-input interfaces, 24 December 2026

The channel 0 map fixed a silent eight-channel Jump Desktop mic in 0.5.16, but it also discarded a mic connected to any other input. On the Mac mini, `testSecondInterfaceInputReachesMeterAndRecording` at `88642eee` put a signal only on input 2 of 6. Both the meter and the converted recording measured 0 RMS.

For dictation on devices with more than two channels, mix by recent power before metering and conversion. An equal average would reduce a lone mic on six inputs by about 16 dB. The [capture design](../docs/design/architecture.md#audioengine) follows Hex `0eb6f16e` (MIT). Mono and stereo keep their existing routing. This does not change meeting capture.

At `f761ceba`, both the meter and recording reached 0.25 RMS on the second buffer. Two further probes exposed problems: inverted copies of the same mic cancelled to zero, and one extreme Float32 sample left the next buffer's RMS at NaN. Bound samples before calculating power. When cancellation leaves the mix more than 10 dB below the strongest weighted contribution, use that input alone for the buffer. A 40 dB cutoff missed inverted copies with a 1% gain difference: the recorded RMS fell from 0.25 to 0.00375.

Needs a real-device check (for cyron): plug a mic into input 2 or later of an interface that reports at least three channels. Leave input 1 quiet. Dictate a sentence, check that the meter responds and confirm the words arrive.
