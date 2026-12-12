# 2026-12-12 upstream watch

Mac transcript timestamps use links in the existing selectable text view.
The waveform owns playback controls, so jumping while the mix loads changes
the pending position without starting another render or cancelling playback.

Shortcut labels read the active layout only for character keys. The event
tap still matches the saved physical code, so switching layouts never
moves the shortcut. Space and function keys keep their familiar names.

English number formatting treats a pound sign as weight only after a form
of "weigh", optionally with an approximation. Someone can lose or gain
money in any region, so neither the region nor those verbs decide the unit.

## Mac mini checks

Removing the three behaviors caused seven assertion failures across the
three new tests. With the fixes, the package suite ran 666 tests with one
skip and no failures. [CI](https://github.com/Srini-B/voiceiq-dictation/actions/runs/48943342858)
passed on `8e2d7f0b`, including both app builds.

In the signed, notarized app in test mode, the synthetic meeting jumped
from 0:05 to 0:24, then after a pause to 0:47 and 1:12. Accessibility
reported Playing. Text selection worked and a meeting without audio had
no links. Switching from US to German changed Left ⌘Y to Left ⌘Z live
on physical key 16. The runner restored the original app, defaults and
input sources. The tested binary matched the build made before the
[GitButler rewrite](2026-12-12-gitbutler-branch-rewrite.md).
