# 30 December 2026: iOS Delete ruler

Cyron chose the blue ruler interaction for Backspace. The old Hex gesture
deleted the first character on press, then reinserted words on reversal.
It could not undo a cancellation reliably or preserve host formatting.
The new gesture defers the first edit until lift or the first repeat tick.
The host owns its text attributes. The keyboard previews with the host’s
caret. [Keyboard behavior and limits](../docs/IOS.md#keyboard).

The Release Simulator regression failed nine assertions on the original
keyboard, including the lost `!` on touch-down. The first implementation
passed 147 checks, with one optional model skip and six non-English tests
excluded. Neon scored it 68: a lift could delete unseen words, typing could
lose overlapping keys, and a field reset could leave a ruler on screen.
The follow-up separates ordinary rollover from an active drag, cancels held
modifiers, shows line breaks, and leaves selections, secure fields and number
pads on ordinary Delete. Neon used 160,081 input and 50,957 output tokens
(47,091 thinking, 978,934 cache read). Weekly quota left: 57.46279% to
56.30327%; five-hour quota: 77.98613% to 73.34802%.

The revised Release Simulator suite passed 148 tests including both Delete
regressions, with the same skip and exclusions. AXe took about 900 ms between
moves, which exercised repeat instead of a drag. The hosted keyboard recording
used timed touch samples at the key plane, not a physical finger. Neon closed
all seven findings at 95, with one new Low for a cancelled Shift that stayed
on. Usage: 106,942 input, 37,315 output, 35,137 thinking, 238,370 cache read.
Weekly remaining 56.30327% to 55.53968%, five-hour 73.34802% to 70.29369%.

The first hosted recording showed the text preview but no ruler in any of
228 frames. The reference had a blue key from 1.38 through 6.12 seconds at
60 fps. Cyron rejected a preview in the suggestion row. The ruler now shares
the keys’ stack and only the host caret previews the deletion. Cancelling a
chord clears one-shot Shift (previously “Friday A” instead of “Friday a”). A
new letter ends repeat without an extra deletion (CodeRabbit).

The installed extension in a separate UIKit Field Zoo app showed the blue
handle from 1.47 through 5.97 seconds across 239 frames at 30 fps. Timed
Simulator samples drove the real key plane. Field Zoo reported positions
25 → 20 → 14 → 7 → 14 with “See you Friday after work” intact, then “See
you Friday” on lift. No marked text or deletion preview in the toolbar.
The uninstrumented Release suite passed 149 tests with one optional model
skip and six non-English exclusions. Physical touch timing remains untested.

Patch 0029 applied to the four files on the original branch base reproduces
the vendored changes byte for byte. Revert the feature commit, including that
patch, to restore the prior gesture on the next keyboard build.
