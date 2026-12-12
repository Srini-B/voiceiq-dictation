# Bluetooth start tone, 2026-12-12

Bluetooth profile changes can send silent buffers before the mic hears the speaker. We adapted Hex `0d798b8a` for the Mac tone. The recorder still writes every buffer. The stall watchdog and the listening indicator still count the first buffer, even if silent.

The write queue checks each buffer before averaging levels for the waveform. The 2.5-second timeout waives the level check only. Without any buffer the mic still needs recovery. Synthetic buffers cover both paths. A headset check must confirm that the first words survive.
