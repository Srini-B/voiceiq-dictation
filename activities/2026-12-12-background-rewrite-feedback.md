# Background rewrite feedback

On December 12, cyron reported that a draft's underline disappeared during the next recording. He couldn't tell whether the writer had finished or the field had kept the transcript.

The Mac now marks the written range for 850 ms after a background swap. If the field doesn't supply usable bounds, the pill reports completion instead. A kept draft shows its reason above the pill for four seconds without playing a sound or interrupting the microphone. The iPhone keyboard uses its own strip because it can't draw over the host app. Neither platform selects text to show feedback.

[PR #354](https://github.com/Srini-B/voiceiq-dictation/pull/354) merged as `b98231fd`. CI passed on `fc3899c0`. The Mac mini passed all 20 draft insertion tests. The old behavior missed the highlight and gave a generic notice. The keyboard tests caught missing previews and a mismatch in casing. All four changed keyboard tests passed on `fc3899c0`. In the iPhone Simulator, both previews matched the field and typing kept the transcript with the reason visible.

The Mac mini signed and notarized the app and DMG at `fc3899c0`. The runner lacked the AssemblyAI test key and the signed writer needed Gateway access. We didn't install the app or verify live Mac recording or VoiceOver. Neon hit the weekly limit. All three bot findings are resolved. CodeRabbit hit its review limit on the final push.
