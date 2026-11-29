# Mac pill: waveform only until hovered (2026-11-29)

**Why.** cyron found the redesigned pill crowded: grip, time, waveform, a ⌘esc
key hint, Cancel and Stop all at once while hands-free, more for a meeting. He
asked for the waveform alone, with the controls shown when the pill expands on
hover, and no key hint.

**What.** Listening, hands-free, processing and meeting-recording pills hug
their waveform (a meeting keeps its record mark, and a slashed mic when muted).
Resting the pointer 120 ms expands the pill; its buttons take clicks 300 ms
later, because at the right anchor Stop grows in under the pointer (Fable on
#179). A new kind of pill starts collapsed. VoiceOver and Switch Control keep
it expanded. The key hint is gone; the pill's panel now shows tooltips while
VoiceiQ is inactive, so Cancel's tooltip names ⌘Esc.

**Meeting player.** The same report said the redesigned meeting page showed
only a Play icon. Main already shows the playback bar under the header; the
redesign preview he saw was captured before that bar reached the branch. No
code change.

**Verification.** PR #179: CI, Fable 5.2 review, signed test-mode build on
the Mac mini (see the PR comments).
