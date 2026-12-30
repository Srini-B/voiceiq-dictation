# 30 December 2026: iOS Delete ruler

Cyron chose the blue ruler interaction for Backspace. The old Hex gesture
deleted the first character on press, then reinserted words on reversal.
It could not undo a cancellation reliably or preserve host formatting.
The new gesture defers the first edit until lift or the first repeat tick.
The suggestion strip previews the deletion because the host owns its text
attributes. [Keyboard behavior and limits](../docs/IOS.md#keyboard).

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
uses timed touch samples at the key plane, not a physical finger.

Patch 0029 applied to the four files on the original branch base reproduces
the vendored changes byte for byte. Revert the feature commit, including that
patch, to restore the prior gesture on the next keyboard build.
