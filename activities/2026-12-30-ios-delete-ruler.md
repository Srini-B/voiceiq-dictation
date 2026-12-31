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
pads on ordinary Delete.

The revised Release Simulator suite passed 148 tests including both Delete
regressions, with the same skip and exclusions. AXe took about 900 ms between
moves, which exercised repeat instead of a drag. The hosted keyboard recording
used timed touch samples at the key plane, not a physical finger. Neon closed
all seven findings at 95, with one new Low for a cancelled Shift that stayed
on.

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

Cyron asked for letter-by-letter control after seeing the word preview.
The ruler now takes one step per third of a letter key (10–12 points).
Neon scored the word-based caret version 74: a limited host could strand
the caret, a draft could lose a normal Delete, and the ruler could appear
before its first step. The revised version checks movement on the current
line before giving feedback and leaves active drafts on ordinary Delete.
Shift can see a pending Delete before it commits, preserving Caps Lock
(Codex). The new tests failed 13 assertions on the word-based version.
The character version passed 150 Release Simulator tests with one optional
model skip and six non-English exclusions.

On the installed extension a 12-point AXe drag removed only the final `!`.
In the eight-second Field Zoo recording, timed key-plane samples moved the
caret from 28 to 22 and back to 25 one character at a time. The host kept
“See you Friday after working” intact until lift removed only “ing”.
The blue key appeared at 1.33 seconds and disappeared after 5.83 seconds.

Neon scored that build 55. Repeated letters could hide a move or make a
reversal look like a refusal. The keyboard now compares the last confirmed
context on both sides, avoids indistinguishable steps before moving, and
keeps a verified partial move for cancellation. A refused first move stays
on ordinary Delete. Only locked Shift needs to see the pending Delete.
Two regressions failed eight assertions before these changes, including
“Hello.a” instead of “Hello.A” and a caret one letter too far left after
cancellation. The Release suite then passed 150 with the same skip and exclusions.

Neon scored the partial-move version 62. In a field showing only five
characters on each side, moving one or three places through “abababab”
can produce the same result. The keyboard now advances one character per
request and retraces those positions in reverse. Losing the verified
position freezes the ruler and prevents deletion.
Before the change, cancelling left ten letters after the caret instead of
eight. The new check and the other 149 Release tests passed, with the same
skip and exclusions.

Neon passed the retrace revision at 94, closing both High findings.
The installed extension repeated the 28 → 22 → 25 reversal in Field Zoo.
All three hosted jobs failed to acquire runners. The [Mac mini fallback](https://github.com/Srini-B/voiceiq-dictation/pull/503#issuecomment-8230269770)
passed both builds and the Core tests on that revision. Three Low findings
led to clamping the blue handle at the available text, allowing repeated
letters when the prefix shrinks, and rejecting a second finger if the
host stops reporting the caret during the first move.
The boundary test failed three assertions before those fixes. The
Release keyboard suite passed 151 tests with the same skip and exclusions.
In the installed extension, a 150-point drag on “aaaa” stopped at 44.67
points. Cancellation returned the caret to position four with no text edit.
Neon confirmed the fixes at 94 and flagged three further edge cases. The
handle now stops smoothly at the boundary. A disrupted drag cancels held
keys too, and the keyboard checks for newly visible text in a sliding
window even when emoji change the window’s character count.

CodeRabbit flagged hosts that count a whole emoji as one cursor unit.
The ruler now records the actual offset needed for each character. Two
tests failed ten assertions before the fixes, including cancellation after
an emoji or combining accent, and a held Return inserting a newline. The
Release suite passed 152 tests with one optional skip and six exclusions.
Both offset conventions used simulated fields. No Safari checks ran.

Neon scored the offset revision 84 because a host that moves one Unicode
scalar at a time could stop inside a compound emoji. The ruler now verifies
each intermediate position and reverses it one unit at a time. The UTF-16
test field initially overflowed when slicing with an unlimited length.
With the fixture corrected, 17 assertions failed on the previous version.
All 152 Release tests passed with the same skip and exclusions, including
commit and cancellation for a skin tone, flag and family emoji, and
cancellation in a short sliding window.

Neon scored the next revision 80. Rolling context could regroup flags or
start midway through an accent. The keyboard now takes boundaries from the
original line and compares the visible UTF-16 units on each side. The first
test run exposed an ambiguous split in a lone family emoji. When several
positions match, the gesture retraces its steps and skips deletion.
The two regressions failed 34 assertions before the fix. The revised Release
suite passed 154 tests with one optional model skip and six exclusions.

In a separate Simulator probe, the installed extension placed the caret
before “fish” in “Blue fish”. In both a UIKit text field and a text view,
an empty mark selected nothing. `setMarkedText("fish", selectedRange:
NSRange(location: 0, length: 4))` selected a new copy in “Blue fishfish”.
Unmarking left both copies and collapsed the host selection, though the
proxy still reported “fish” selected. The ruler keeps its caret preview
to avoid rewriting existing text. No Safari or physical phone checks ran.

Neon scored the next revision 65. A clipped family emoji counted as two
steps, leaving “hell” instead of “hello👨‍👩‍👧‍👦”. Codex reproduced a misplaced
caret after a clipped flag. CodeRabbit found a partial flag preview and
a delayed move that turned “abc” into “ac” on lift. The ruler stops before
visible fragments and consumes an unconfirmed drag without a tap. Equal
growth and shrinkage on opposite sides help resolve a lone emoji. The new
cases failed 14 assertions before the fixes. The Release suite passed 158
tests with one optional model skip and six exclusions.

Neon scored that revision 82. Shorter windows hid a joiner until the
caret moved. The ruler now checks the newly revealed boundary and backs
out of partial characters. The regression reproduced a split family emoji
and a Tamil consonant cluster before the fix. The Release suite passed
159 tests with one optional model skip and six exclusions.

Neon scored the boundary check 82 because it also blocked ordinary spaces
and punctuation after a joiner. The guard now checks whether the original
window hid a possible base. Unclipped Tamil, trailing spaces and clipped
decomposed Hangul passed in both cursor modes. The Release suite again
passed 159 tests with the same skip and exclusions.

Neon scored the narrower check 82. A visible prefix made entirely of
modifiers or joiners still hid the base. The ruler now rejects those
ambiguous joins for letters and emoji. The clipped cases failed before
the change and the same Release suite passed afterwards.

On 31 December Cyron saw the caret move about 260 ms before the slider first
appeared: the first step ran on the touch move and the ruler followed through
SwiftUI. The ruler now shows at offset zero first, and the caret waits for its
`onAppear` plus two display frames, then jumps to the finger’s latest position.
This reverses the earlier choice to show the ruler only after a confirmed step;
a refused first step now retracts it instead. A lift during the wait still
deletes, but only up to the last reported move, so the lift point cannot add
unseen characters, and cancellation still only restores. The Release Simulator
suite passed 159 tests with one optional skip and six exclusions. In Field Zoo
the blue Delete cap appeared before the first caret step. Returning to zero
sent no edits. A second drag deleted only `ing` on lift. A third drag dismissed
the ruler on the next same-tick move after the host added `!`, keeping the edit.
Native highlighting stayed in a separate experiment: it selected within an
active composition but could not safely extend into committed text.

Neon scored the timing change 82 with two Medium and three Low findings. A
finger that rebounded under 10 points during the two-frame wait skipped the
cursor check; the check now runs once the ruler shows. An early lift stepped
to the last held position, ticking and moving the caret even when the lift
came back to the start; it now steps only as far as both reach. A host edit
before the threshold could flash the ruler; the start now verifies the field
first. A late `onAppear` from an earlier slide could release the current one;
it now carries its slide number. The retracting clip lost its last 4 points
in one frame; its margin now shrinks with it. A Simulator run on b21a51e1 also
found data loss: with a pending draft the caret is blocked, so a Delete drag
was ignored and hold-repeat then wiped the field even after the finger came
back. Such a drag now ends the touch before repeat, with no tap on lift; the
existing check that expected a tap after a blocked drag now expects none. New
tests cover both Medium findings and the blocked drag. They failed on the
previous head. The fixed Release Simulator suite passed 162 tests with one
optional skip and six exclusions. On the same synthetic pending draft, a
hold and reversal left 22 of 28 characters on 0.31.0 and none on 0.32.0.
The fixed keyboard kept all 28 and the original marked range through lift.
A further Neon Low: a draft arriving after Delete went down on an empty line
or a selection left the block unseen, so the drag fell through to a tap. On
an empty line the drag now asks again whether the caret may move; a new test
caught the lost newline before the fix. The Release suite then passed 163
tests with one optional skip and six exclusions. Field Zoo recorded no edits
after the pending draft appeared, including through reversal and lift.

Patch 0029 applied to the four files on the original branch base reproduces
the vendored changes byte for byte. Revert the feature commits, including that
patch, to restore the prior gesture on the next keyboard build.

## 31 December: dismiss a stale preview

The 0.32.0 review found that losing the caret cancelled deletion but left
the ruler visible until lift. The key plane now clears the preview on the
move that detects the loss. The pre-lift assertion failed on 0.32.0 and
passed with the fix. The Release Simulator suite passed 159 tests with one
optional skip and six exclusions. In Field Zoo, the host added `!` during
a timed drag. The next move cleared the preview 1.6 seconds before lift,
and the field kept the complete text. Patch 0029 replayed byte for byte.

Neon scored the first fix 96 and found that a move within the same tick
skipped the caret check. That assertion failed before the follow-up and
the same suite passed after it. A one-point move within tick three cleared
the preview in Field Zoo without deleting the host’s edit.

## 31 December: show what lift will delete

In the field recording the caret moved, but the strip still said “Open
VoiceiQ to finish”. The ruler now borrows the entire strip to highlight
the verified suffix in context. The strip and lift share the same slice of
the original line, not an estimate from the finger position. No new proxy
reads, edits or notifications are needed. Tests cover reversal, lift,
cancellation and unavailable or secure context. The Release Simulator suite
passed 165 tests with one optional skip and six exclusions. In light and
dark, the preview reached from a synthetic final through typed letters into
existing text. Field Zoo logged no autosaves during drag or cancellation
and one after lift, matching the baseline. The host’s later edit survived.

## 31 December: keep the preview through lift

A 33-point left drag held for 880 ms without context erased ten characters
on 0.31.0 and nine on 0.32.0. Repeat ran before lift. The keyboard now
consumes that drag while preserving a stationary hold and a host selection.
Lift uses the last verified highlight even if its final coordinate differs.
Returning the preview to zero cancels. The strip measures from the end of
the line to avoid laying out distant text on every move.

The first recording still showed Undo dictation fading over suggestions.
The keyboard now settles those changes behind the preview and restores
suggestions after it disappears. Light and dark recordings showed a clean
handoff and a single save after lift. Release keyboard tests passed 168,
with one optional skip and six exclusions.

With “Friday” selected in “See you Friday”, a 10-point drag held for
880 ms left “Se” on main and emptied the field with the 0.32.0 keyboard.
The selection bypassed the ruler, leaving repeat armed. Crossing the same
threshold now stops repeat without consuming the selection’s delete on lift.
