# Mac pill: waveform only until hovered (2026-11-29)

**Why.** cyron found the redesigned pill crowded: grip, time, waveform, a ⌘esc
key hint, Cancel and Stop all at once while hands-free, more for a meeting. He
asked for the waveform alone, with the controls shown when the pill expands on
hover, and no key hint.

**What.** Listening, hands-free, processing and meeting-recording pills hug
their waveform.
Resting the pointer 120 ms expands the pill; its buttons take clicks 300 ms
later, because at the right anchor Stop grows in under the pointer (Fable on
#179). A new kind of pill starts collapsed. VoiceOver and Switch Control keep
it expanded. The key hint is gone; the pill's panel now shows tooltips while
VoiceiQ is inactive, so Cancel's tooltip names ⌘Esc.

**Waveform (cyron, same day).** He then asked for the meeting section's
waveform on the pill: one-sided while dictating, double-sided for a meeting.
Dictation draws `LiveDictationWaveform` (PRs #180 and #185, shared with the
iPhone keyboard) from the mic's RMS every 100 ms, centred both ways with no
line after cyron's later "no underline, make it center vertically"; the meeting pill draws the
meeting window's split bars (`LiveWaveBars`, you above, the call below)
from `MeetingEngine.liveLevels`, which replaces its record mark; muted and collapsed, it still adds a red slashed mic (Fable on #179:
grey dots alone read like a quiet mic). Processing keeps its 5-bar working animation.

**No red dot, capsule while recording (cyron, same day).** He asked to drop
the red dot beside every live waveform and for the meeting tab's live
waveform to take the player's capsule instead of a full-width strip.
`LiveMeetingWaveform` (Mac and iPhone) now draws in the playback pill's
capsule (`meetingCapsule()`) and neither it nor the meeting pill draws the
dot. The Mac recording card loses its red tint; the red mark beside
"Recording" stays.

**Follow-ups from #182.** The playback bar now draws `meetingCapsule()`, so
the live and played capsules share one definition. Recording lengths in the
History list, the dictation meta line and the iPhone duration chip use the
player's `MeetingPlaybackBar.clock` (rounds down), so a 24.8 s dictation
reads 0:24 everywhere instead of 0:25 in the list and 0:24 in the player.

**Meeting player.** The same report said the redesigned meeting page showed
only a Play icon. Main already shows the playback bar under the header; the
redesign preview he saw was captured before that bar reached the branch. No
code change.

**Verification.** PR #179: CI, Fable 5.2 review, and a signed test-mode build
on the Mac mini, recorded in the PR.
