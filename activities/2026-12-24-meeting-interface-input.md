# Meeting microphone inputs, 24 December 2026

The 0.26.1 meeting recorder selected the first channel on devices with more than two inputs. At `8874a9a2` the Mac mini recorded zero RMS on both the first and second buffers with only input 2 (interleaved) or input 8 (planar) active. Four assertions failed. The mono and stereo control matched the default Apple converter sample for sample.

Share dictation’s power mix, but keep a separate state per microphone attachment. Meetings retain their existing mono and stereo mapping, buffer lengths, mute and gap handling. The change ends at the local track, before speaker detection. Revert this PR to restore first-channel capture on larger interfaces.
