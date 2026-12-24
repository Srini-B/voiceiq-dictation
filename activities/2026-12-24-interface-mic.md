# Dictation on multi-input interfaces, 24 December 2026

The channel 0 map fixed a silent eight-channel Jump Desktop mic in 0.5.16, but it also discarded a mic connected to any other input. On the Mac mini, `testSecondInterfaceInputReachesMeterAndRecording` at `88642eee` put a signal only on input 2 of 6. Both the meter and the converted recording measured 0 RMS.

For dictation on devices with more than two channels, mix by recent power before metering and conversion. An equal average would reduce a lone mic on six inputs by about 16 dB. The [capture design](../docs/design/architecture.md#audioengine) follows Hex `0eb6f16e` (MIT). Mono and stereo keep their existing routing. This does not change meeting capture.

Needs a real-device check (for cyron): plug a mic into input 2 or later of an interface that reports at least three channels. Leave input 1 quiet. Dictate a sentence, check that the meter responds and confirm the words arrive.
