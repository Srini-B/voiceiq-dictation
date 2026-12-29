# 28 Dec 2026: Turning off call offers clears the last call

Transcripted #2792 prompted a check of VoiceiQ at `015f6ca3`. A Linux Swift
replay used the detector's polling logic, meeting transitions and HUD offer
methods with synthetic Zoom reads, a stand-in pill and a recording-entry spy.
Off alone never started capture. The visible offer still accepted a click,
the queued one returned after dictation (even over a manual recording), and
Option-M inherited Zoom after an offer timed out.

Switch-off now withdraws offers independently of recording phase. Each fresh
detector session ignores old ticks and reads. The replay showed no late start,
no queued offer, a nil manual source and the same recording after dictation.
With a read held across off/on, the first fresh hit stayed idle and the second
offered Zoom. Explicit dismissal still suppressed it. A separate replay of
the settings observer delivered two rapid changes as on/on before the fix and
off/on synchronously after it.

These checks did not run Apple frameworks or capture audio. On 29 Dec, the
same replay passed after rebasing onto the published 0.30.0 baseline.
