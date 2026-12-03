# iPhone keyboard: the space bar types its space at once (2026-12-03)

cyron on 0.9.0 (TestFlight build 95): with the cursor placed mid-text, a space-bar tap seemed to do nothing, and the space showed up only once the next word was typed. It happened with plain typing too, not just after a dictation.

## Cause

This comes from Hex's smart space (`FullKeyboardEngine+SmartSpace.swift`, `holdsTypedSpace`, read by `typeSpace`). When the cursor is right after a word or mark and the text after it starts with a space or a closing mark, the space bar holds its space instead of typing it. The held space goes in only before the next word. Hex does this so that retyping a selected word doesn't leave two spaces. Because the tap changes nothing in the field, it looks like a broken space bar. A second tap while the space is held was swallowed too. The code is the same in 0.9.0 and on main; neither the Hex sync in #234 (patches 0013 and 0014) nor the one in #258 changed it.

On the Mac mini (iPhone 17 Simulator, iOS 27.0), the real keyboard was tested in the app's Try it field, with a temporary log in `typeSpace`:

- Typed "See you tomorrow", caret after "you": the keyboard read before "See you", after " tomorrow", hold on. The field stayed the same, and typing "and" then gave "See you and tomorrow".
- The same text pasted, as a dictation would put it in: same result.
- Caret inside a word ("to|morrow"): hold off, and the space went in at once. This doesn't reproduce, and no code path holds a space inside a word. A caret placed by tap often snaps to the word's edge. In one run the caret looked like it was inside "tomorrow", but the keyboard read it as right after "you". cyron's inside-a-word report is probably that same case.

## Fix

`0016-voiceiq-space-bar-types-at-once.patch`: the space bar always types its space, which is what Apple's keyboard does. A space still held after a word picked from the strip mid-text goes in when space is tapped, and is a typed space from then on: a second space types another (". " when quick), and a mark keeps it, as after a space tapped at the end of the text. Picks and swiped words still hold their own space. The trade-off: tapping space between words and then moving away leaves two spaces, as it does on Apple's keyboard.

## Verification

- `SpellingCaseTests.testSpaceGoesInAtOnceAnywhereInTheText` checks a space typed at the start, inside a word, between words and at the end of the text: plain, after typing mid-text, after a strip pick, and after a dictation. On the test-only commit it failed 5 times, all in the between-words cases. With the fix, the whole KeyboardTests target passed: 48 tests, 0 failures.
- The real keyboard in the Simulator, after the fix: "See you  tomorrow" appears at once, typing the next word gives "See you and tomorrow", the inside-a-word case gives "See you to morrow", and pasted text behaves the same.
- After the rebase onto the Hex 5a9d956c sync (#258), KeyboardTests passed at ff33252d (49 tests, 0 failures).
- Neon's first review (78/100) found that the space typed for a held one was itself swallowed by the next tap, so ". " took three taps and a slow second tap typed nothing; the space also reached the text-edit observers late. It is now a plain typed space, reported through `didEdit`. Tests cover a quick and a slow second space and a comma after it, and a space right before a closing mark.
- Not yet checked on a real iPhone.
