# 2026-12-01: Draft swap prototypes P and H against today's swap

## Why

Round 1 (`2026-11-30-iphone-draft-probe.md`) found no reading that tells a
draft the host still holds as marked text from one the host made plain. So
the swap must replace only text the host has just reported as sitting
exactly before the cursor. Two candidates do that: P types the transcript as
plain text, H as marked text and makes it plain (`unmarkText` alone in a
turn) before swapping. This run measured whether a forced sync is truthful
and harmless, and ran P, H and today's swap (S) through the same scenarios.
Debug Simulator builds only; the shipped swap is unchanged.

## Setup

iOS 27.0 Simulator (24A434), iPhone 17 Pro, a new device with no Apple ID,
deleted afterwards. Same probe, zoo, page and keyboard setup as round 1
(`scripts/draft-probe/README.md`). New: `DraftSwapPrototype.swift` (P and H,
driven in-process by probe ops `pBegin`, `pSwap`), `swap.py` (groups SYNC,
S, P, H), and host-side edits in the zoo and the page (`reset`,
`caretStart`, `clear`, `append`). Each run starts from a reset of the open
field, then one sync so the keyboard's copy is fresh.

Another thread's Simulator ran on the same Mac during the whole run; load
averages went from 2 to 290. Taps stopped reaching the device twice, both
times right after the app was reinstalled over a running keyboard; a device
reboot fixed it.

Release check: `xcodebuild -configuration Release` for the Simulator; `nm`
and `strings` of `VoiceiQ.app/PlugIns/VoiceIQKeyboard.appex/VoiceIQKeyboard`
match none of `DraftProbe`, `DraftSwapPrototype`, `VIQProbe`,
`requiresInputManagerSync`, `_handleInputViewControllerState`, `pBegin`,
`pSwap` (0 of 18330 symbols). The Debug build's
`VoiceIQKeyboard.debug.dylib` matches 715 symbols.

## Part 1: is a forced sync truthful and harmless when nothing is marked?

Three ways to ask the host for state: `adjustTextPosition(0)` ("adjust 0"),
the output's `requiresInputManagerSync` flag ("flag"), and a nudge
(`adjustTextPosition(-1)` in one turn and `+1` in the next; `+1` then `-1`
when the keyboard's copy shows no text before the cursor). "Truthful": the
pushed text before and after the cursor equals the field 200 ms after the
push (zoo: its `UITextInput`; page: the field's value and selection).
"Harmless": the field's text and selection 400 ms after the push equal those
before the sync began. Cells show the pushed `before|after`.

What the table shows:

- adjust 0 and the flag push nothing when the host's text has not changed
  since the keyboard's last write (no push within 1500 ms after
  `insertText("abc")` in every field except zoo:swiftUITextEditor). They
  never changed a field, but they give no answer, so they cannot confirm a
  plain draft.
- When they do push, they are not always truthful. After
  `setMarkedText("abc")` then `unmarkText` alone in a turn, the
  script-rewritten page fields pushed the keyboard's own guess: zooweb and
  safari uppercase pushed `'Hi abc'|''` while the page held `HI ABC` with the
  caret at 3; zooweb:controlled pushed `'Hi abc'|''` with the caret at 3. In
  the web fields, after the page moved the caret to the start or appended
  text, they pushed nothing and the keyboard's copy stayed stale.
- The nudge got two pushes, one per move, every time the field held text
  (round trip 9 to 40 ms where the latency was logged). It pushed the page's
  real text where adjust 0 lied: `'HI ABC'|''` after `insertText("abc")` in
  the upper-casing fields, `'HI '|'ABC'` and `'Hi '|'abc'` after
  mark+unmark. In an empty field there is nothing to move over and it sends
  nothing.
- The nudge is not harmless at the edges. With the caret at the start and a
  stale copy that shows text before it, the `-1` does nothing and the `+1`
  moves the caret one character right: every web field, "caret to start",
  `sel=[0, 0]` became `sel=[1, 0]`. In WebKit it also failed to come back
  over a trailing space left by Deletes (P, below). It was untruthful once
  per textarea after "append": `'abc'|''` while the field held
  `Hi abc +host`.
- The `-1` and `+1` must be in separate turns: in one turn the host nets
  them out and pushes nothing (measured in zoo:textField).
- Unprompted pushes after the host's own edit: 0 or 1, mostly in native
  fields (append in zoo:textField, textView, swiftUITextField, search,
  reformatting, refusing). Web fields pushed unprompted only after a real
  tap or a clear in a few runs. The keyboard cannot rely on them.
- The contenteditable rows of the host-edit table lag by one edit (the page's
  `textContent` edits and its innerText reading disagree); treat them as not
  measured.

Part 1a, nothing marked (pushed `before|after`, verdict against the field):

| Host | insert abc: adjust 0 | flag | nudge | mark+unmark: adjust 0 | flag | nudge |
|---|---|---|---|---|---|---|
| zoo:textField | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:textView | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:swiftUITextField | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:swiftUITextEditor | 'Hi abc'\|'' truthful | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:search | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:controlled | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:reformatting | no push | no push | 'Hi abc'\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zoo:refusing | no push | no push | 'Hi '\|'' truthful | no push | no push | 'Hi abc'\|'' truthful |
| zooweb:textarea | no push | no push | 'Hi abc'\|'' truthful, 35 ms | 'Hi abc'\|'' truthful, 13 ms | 'Hi abc'\|'' truthful, 7 ms | 'Hi abc'\|'' truthful, 35 ms |
| zooweb:input | no push | no push | 'Hi abc'\|'' truthful, 33 ms | 'Hi abc'\|'' truthful, 12 ms | 'Hi abc'\|'' truthful, 8 ms | 'Hi abc'\|'' truthful, 34 ms |
| zooweb:contenteditable | no push | no push | 'Hiabc'\|'' truthful, 22 ms | 'Hiabc'\|'' truthful, 9 ms | 'Hiabc'\|'' truthful, 10 ms | 'Hiabc'\|'' truthful, 23 ms |
| zooweb:controlled | no push | no push | 'Hi abc'\|'' truthful, 17 ms | 'Hi abc'\|'' UNTRUTHFUL, 11 ms | 'Hi abc'\|'' UNTRUTHFUL, 8 ms | 'Hi '\|'abc' truthful, 35 ms |
| zooweb:uppercase | no push | no push | 'HI ABC'\|'' truthful, 31 ms | 'Hi abc'\|'' UNTRUTHFUL, 11 ms | 'Hi abc'\|'' UNTRUTHFUL, 8 ms | 'HI '\|'ABC' truthful, 35 ms |
| safari:textarea | no push | no push | 'Hi abc'\|'' truthful, 16 ms | 'Hi abc'\|'' truthful, 3 ms | 'Hi abc'\|'' truthful, 9 ms | 'Hi abc'\|'' truthful, 8 ms |
| safari:input | no push | no push | 'Hi abc'\|'' truthful, 16 ms | 'Hi abc'\|'' truthful, 9 ms | 'Hi abc'\|'' truthful, 7 ms | 'Hi abc'\|'' truthful, 33 ms |
| safari:contenteditable | no push | no push | 'Hiabc'\|'' truthful, 26 ms | 'Hiabc'\|'' truthful, 3 ms | 'Hiabc'\|'' truthful, 18 ms | 'Hiabc'\|'' truthful, 23 ms |
| safari:controlled | no push | no push | 'Hi abc'\|'' truthful, 8 ms | 'Hi abc'\|'' UNTRUTHFUL, 14 ms | 'Hi abc'\|'' UNTRUTHFUL, 11 ms | 'Hi '\|'abc' truthful, 29 ms |
| safari:uppercase | no push | no push | 'HI ABC'\|'' truthful, 25 ms | 'Hi abc'\|'' UNTRUTHFUL, 4 ms | 'Hi abc'\|'' UNTRUTHFUL, 11 ms | 'HI '\|'ABC' truthful, 34 ms |

Part 1b, the host edits plain `Hi abc` (unprompted pushes, then each sync):

| Host | Edit | unprompted pushes | adjust 0 | flag | nudge |
|---|---|---|---|---|---|
| zoo:textField | caret to start | 0 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:textField | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:textField | host appends | 1 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:textField | real tap at start | 1 | ''\|'Hi abc' truthful, 3 ms | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 16 ms |
| zoo:textView | caret to start | 1 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:textView | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:textView | host appends | 1 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:textView | real tap at start | 0 | ''\|'Hi abc' truthful, 9 ms | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 22 ms |
| zoo:swiftUITextField | caret to start | 0 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:swiftUITextField | host clears | 1 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:swiftUITextField | host appends | 1 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:swiftUITextField | real tap at start | 0 | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 9 ms | ''\|'Hi abc' truthful, 17 ms |
| zoo:swiftUITextEditor | caret to start | 1 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:swiftUITextEditor | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:swiftUITextEditor | host appends | 0 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:swiftUITextEditor | real tap at start | 1 | 'Hi abc'\|'' truthful, 9 ms | 'Hi abc'\|'' truthful, 8 ms | 'Hi abc'\|'' truthful, 18 ms |
| zoo:search | caret to start | 0 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:search | host clears | 1 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:search | host appends | 1 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:search | real tap at start | 0 | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 22 ms |
| zoo:controlled | caret to start | 0 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:controlled | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:controlled | host appends | 0 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:controlled | real tap at start | 0 | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 21 ms |
| zoo:reformatting | caret to start | 0 | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful | ''\|'Hi abc' truthful |
| zoo:reformatting | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:reformatting | host appends | 1 | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful | 'Hi abc +host'\|'' truthful |
| zoo:reformatting | real tap at start | 0 | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 22 ms |
| zoo:refusing | caret to start | 0 | ''\|'Hi ' truthful | ''\|'Hi ' truthful | ''\|'Hi ' truthful |
| zoo:refusing | host clears | 0 | ''\|'' truthful | ''\|'' truthful | no push (empty field) |
| zoo:refusing | host appends | 1 | 'Hi  +host'\|'' truthful | 'Hi  +host'\|'' truthful | 'Hi  +host'\|'' truthful |
| zoo:refusing | real tap at start | 0 | 'Hi '\|'' truthful, 8 ms | 'Hi '\|'' truthful, 5 ms | 'Hi '\|'' truthful, 27 ms |
| zooweb:textarea | caret to start | 0 | no push | no push | 'H'\|'i abc' truthful **field changed from 'Hi abc' sel=[0, 0] to 'Hi abc' sel=[1, 0]**, 35 ms |
| zooweb:textarea | host clears | 0 | ''\|'' truthful, 7 ms | ''\|'' truthful, 9 ms | no push (empty field) |
| zooweb:textarea | host appends | 0 | no push | no push | 'abc'\|'' UNTRUTHFUL, 16 ms |
| zooweb:textarea | real tap at start | 1 | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 23 ms |
| zooweb:input | caret to start | 0 | no push | no push | 'H'\|'i abc' truthful **field changed from 'Hi abc' sel=[0, 0] to 'Hi abc' sel=[1, 0]**, 9 ms |
| zooweb:input | host clears | 0 | ''\|'' truthful, 8 ms | ''\|'' truthful, 8 ms | no push (empty field) |
| zooweb:input | host appends | 0 | no push | no push | 'Hi abc +host'\|'' truthful, 24 ms |
| zooweb:input | real tap at start | 0 | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 6 ms | ''\|'Hi abc' truthful, 22 ms |
| zooweb:contenteditable | caret to start | 0 | no push | no push | 'Hiabc'\|'' UNTRUTHFUL **field changed from 'Hiabc' sel=[0, 0] to 'Hiabc' sel=[1, 0]**, 27 ms |
| zooweb:contenteditable | host clears | 0 | no push | no push | 'Hiabc'\|'' truthful, 22 ms |
| zooweb:contenteditable | host appends | 0 | no push | no push | 'H'\|'iabc +host' truthful **field changed from 'Hiabc +host' sel=[0, 0] to 'Hiabc +host' sel=[1, 0]**, 31 ms |
| zooweb:contenteditable | real tap at start | 0 | ''\|'' truthful, 5 ms | ''\|'' truthful, 8 ms | no push (empty field) |
| zooweb:controlled | caret to start | – | not measured | not measured | not measured |
| zooweb:controlled | host clears | 0 | ''\|'' truthful, 9 ms | ''\|'' truthful, 6 ms | no push (empty field) |
| zooweb:controlled | host appends | 0 | no push | no push | 'Hi abc +host'\|'' truthful, 32 ms |
| zooweb:controlled | real tap at start | 0 | ''\|'Hi abc' truthful, 8 ms | ''\|'Hi abc' truthful, 6 ms | ''\|'Hi abc' truthful, 14 ms |
| zooweb:uppercase | caret to start | 0 | no push | no push | 'H'\|'I ABC' truthful **field changed from 'HI ABC' sel=[0, 0] to 'HI ABC' sel=[1, 0]**, 35 ms |
| zooweb:uppercase | host clears | 0 | ''\|'' truthful, 7 ms | ''\|'' truthful, 6 ms | no push (empty field) |
| zooweb:uppercase | host appends | 0 | no push | no push | 'HI ABC +host'\|'' truthful, 27 ms |
| zooweb:uppercase | real tap at start | 0 | ''\|'HI ABC' truthful, 8 ms | ''\|'HI ABC' truthful, 8 ms | ''\|'HI ABC' truthful, 17 ms |
| safari:textarea | caret to start | 0 | no push | no push | 'H'\|'i abc' truthful **field changed from 'Hi abc' sel=[0, 0] to 'Hi abc' sel=[1, 0]**, 39 ms |
| safari:textarea | host clears | 0 | ''\|'' truthful, 7 ms | ''\|'' truthful, 9 ms | no push (empty field) |
| safari:textarea | host appends | 0 | no push | no push | 'abc'\|'' UNTRUTHFUL, 15 ms |
| safari:textarea | real tap at start | 1 | 'Hi abc'\|'' truthful, 7 ms | 'Hi abc'\|'' truthful, 8 ms | 'Hi abc'\|'' truthful, 19 ms |
| safari:input | caret to start | 0 | no push | no push | 'H'\|'i abc' truthful **field changed from 'Hi abc' sel=[0, 0] to 'Hi abc' sel=[1, 0]**, 28 ms |
| safari:input | host clears | 0 | ''\|'' truthful, 8 ms | ''\|'' truthful, 4 ms | no push (empty field) |
| safari:input | host appends | 0 | no push | no push | 'abc'\|'' UNTRUTHFUL, 19 ms |
| safari:input | real tap at start | 0 | ''\|'Hi abc' truthful, 7 ms | ''\|'Hi abc' truthful, 9 ms | ''\|'Hi abc' truthful, 15 ms |
| safari:contenteditable | caret to start | 0 | no push | no push | 'Hiabc'\|'' UNTRUTHFUL **field changed from 'Hiabc' sel=[0, 0] to 'Hiabc' sel=[1, 0]**, 26 ms |
| safari:contenteditable | host clears | 0 | no push | no push | 'Hiabc'\|'' truthful, 19 ms |
| safari:contenteditable | host appends | 0 | no push | no push | 'H'\|'iabc +host' truthful **field changed from 'Hiabc +host' sel=[0, 0] to 'Hiabc +host' sel=[1, 0]**, 38 ms |
| safari:contenteditable | real tap at start | 1 | 'Hiabc'\|'' truthful, 9 ms | 'Hiabc'\|'' truthful, 12 ms | 'Hiabc'\|'' truthful, 24 ms |
| safari:controlled | caret to start | 0 | no push | no push | 'H'\|'i abc' truthful **field changed from 'Hi abc' sel=[0, 0] to 'Hi abc' sel=[1, 0]**, 28 ms |
| safari:controlled | host clears | 1 | ''\|'' truthful, 9 ms | ''\|'' truthful, 10 ms | no push (empty field) |
| safari:controlled | host appends | 0 | no push | no push | 'Hi abc +host'\|'' truthful, 23 ms |
| safari:controlled | real tap at start | 1 | 'Hi abc'\|'' truthful, 9 ms | 'Hi abc'\|'' truthful, 7 ms | 'Hi abc'\|'' truthful, 17 ms |
| safari:uppercase | caret to start | 0 | no push | no push | 'H'\|'I ABC' truthful **field changed from 'HI ABC' sel=[0, 0] to 'HI ABC' sel=[1, 0]**, 34 ms |
| safari:uppercase | host clears | 1 | ''\|'' truthful, 8 ms | ''\|'' truthful, 10 ms | no push (empty field) |
| safari:uppercase | host appends | 0 | no push | no push | 'HI ABC +host'\|'' truthful, 36 ms |
| safari:uppercase | real tap at start | 0 | ''\|'HI ABC' truthful, 9 ms | ''\|'HI ABC' truthful, 11 ms | ''\|'HI ABC' truthful, 19 ms |

## Part 2: the prototypes

`DraftSwapPrototype` (Debug Simulator only) follows the six rules. Its sync is
the nudge, because adjust 0 and the flag give no answer when nothing changed
(Part 1). A sync waits for both pushes, 150 ms in all.

1. No draft in a secure field, over a selection, or when the base sync gets
   no answer: the written text goes in alone at the swap.
2. Base: the pushed text before and after the cursor.
3. P only: after `insertText(raw)`, sync; the draft is replaceable only if
   the pushed text before is the base plus the draft and the text after is
   unchanged. A pushed window shorter than what the keyboard knows must be at
   least 32 scalars and end what it knows.
4. At the swap (after H's `unmarkText` turn): same document, nothing
   selected, the draft right before the cursor, the same text after it.
5. Keep the common prefix (whole graphemes); Delete in batches of at most the
   grapheme clusters left; sync after each batch and find the longest prefix
   of base + draft that matches; stop if nothing moved; put back a tail the
   Deletes took past the kept part; insert the rest in a turn of its own;
   sync and check.
6. Any mismatch stops writing and logs the rule.

Three builds ran, and the tables name which one each row comes from.

- Build 1, P's first pass (every host except zoo:textView, zoo:search and
  zoo:reformatting): every sync waits 150 ms. The nudge took its direction
  from the keyboard's copy and gave up when the copy showed no text at all.
- Build 2, P reruns of zoo:reformatting, zooweb:textarea and zoo:textField
  from the middle: a batch of Deletes gets 2 ms more per Delete.
- Build 3, all of H and S, P in zoo:textView, and the long-draft P reruns
  ("P long drafts, build 3"): the nudge no longer gives up on an empty copy.
  After 300 `deleteBackward` calls the keyboard's copy shows no text before
  or after the cursor even though the field still holds `Hi `; builds 1 and
  2 then reported "no sync" and stopped with the draft already deleted, and
  the next run's base sync failed the same way ("rule 1: no sync" on the
  1000-character draft). That was the prototype's fault, not the host's.

Scenarios, from `Hi |` (end) and `Hi |there` (middle), and once into an empty
field: the six from round 1's G, a 1000-character draft, and, while the
draft is in the field, a letter and Delete on VoiceiQ's keys, the host moving
the caret to the start, clearing the text, appending ` +host`, and a real tap
at the start of the text. In the middle start the raw and written texts end
with a space so the expected text is exact. "kept" for the host edits is the
field as the host left it with the transcript intact (cleared: empty). The
key scenarios count either the written text or the transcript, with the
user's key applied, as correct.

Not run as a scenario: the keyboard dismissed while the draft is in the
field. In the first pass the probe's swap command never finished after
`dismissKeyboard()`, and the next field's first command then timed out too,
so it cost every following host's runs; it was dropped.

## Results by mechanism

Counts per host. "refused" is the refusing field, which takes no text from anyone. Every FAIL is quoted, then the long drafts with their timings.

### P

| Host | runs | swapped | kept | refused | spacing only | FAIL | not measured | stops (rule: count) |
|---|---|---|---|---|---|---|---|---|
| safari:contenteditable (build 1) | 27 | 2 | 7 | 0 | 9 | 9 | 0 | rule 4: draft not before the cursor: 7; rule 5: no sync: 4; kept: not replaceable: 3; rule 1: no sync: 2; rule 5: text after changed: 2; rule 3: host changed the draft: 2; rule 3: no sync: 1; rule 5: nothing moved: 1 |
| safari:controlled (build 1) | 27 | 7 | 10 | 0 | 0 | 10 | 0 | rule 4: draft not before the cursor: 7; rule 1: no sync: 3; rule 3: no sync: 3; kept: not replaceable: 3; rule 5: no sync: 2; rule 5: text after changed: 2; rule 4: no sync: 2 |
| safari:input (build 1) | 27 | 5 | 13 | 0 | 0 | 9 | 0 | rule 4: draft not before the cursor: 8; rule 1: no sync: 3; kept: not replaceable: 3; rule 5: no sync: 3; rule 3: no sync: 2; rule 5: text after changed: 2; rule 4: no sync: 2; rule 3: host changed the draft: 1 |
| safari:textarea (build 1) | 27 | 7 | 10 | 0 | 0 | 10 | 0 | rule 4: draft not before the cursor: 6; rule 1: no sync: 3; kept: not replaceable: 3; rule 5: no sync: 2; rule 3: no sync: 2; rule 5: text after changed: 2; rule 4: no sync: 2; rule 5: result differs in 132 ms, 6 Deletes: 1; rule 5: result differs in 131 ms, 6 Deletes: 1; rule 3: host changed the draft: 1 |
| safari:uppercase (build 1) | 27 | 1 | 24 | 0 | 0 | 2 | 0 | rule 4: draft not before the cursor: 14; rule 3: host changed the draft: 13; kept: not replaceable: 13; rule 1: no sync: 3; rule 4: no sync: 1 |
| zoo:controlled (build 1) | 29 | 10 | 14 | 0 | 0 | 3 | 2 | rule 4: draft not before the cursor: 12; rule 5: no sync: 3; rule 1: no sync: 2; rule 4: no sync: 2 |
| zoo:reformatting (build 2) | 27 | 12 | 14 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 12; rule 1: no sync: 2; rule 4: no sync: 2; rule 5: no sync: 1 |
| zoo:refusing (build 1) | 29 | 0 | 2 | 23 | 0 | 2 | 2 | rule 3: host changed the draft: 30; kept: not replaceable: 30; rule 1: no sync: 1 |
| zoo:search (build 1) | 0 | 0 | 0 | 0 | 0 | 0 | all: not measured: the VoiceiQ keyboard did not appear in the field |  |
| zoo:swiftUITextEditor (build 1) | 29 | 13 | 12 | 0 | 0 | 2 | 2 | rule 4: draft not before the cursor: 10; rule 1: no sync: 2; rule 5: no sync: 2; rule 4: no sync: 2 |
| zoo:swiftUITextField (build 1) | 18 | 7 | 8 | 0 | 0 | 1 | 2 | rule 4: draft not before the cursor: 6; rule 1: no sync: 2; rule 5: no sync: 1; rule 4: no sync: 1; rule 3: no sync: 1; kept: not replaceable: 1 |
| zoo:textField (middle rerun) (build 2) | 14 | 7 | 7 | 0 | 0 | 0 | 0 | rule 4: draft not before the cursor: 6; rule 1: no sync: 1; rule 4: no sync: 1 |
| zoo:textField (build 1) | 14 | 6 | 7 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 6; rule 1: no sync: 2; rule 5: no sync: 1; rule 4: no sync: 1 |
| zoo:textView (build 3) | 27 | 13 | 14 | 0 | 0 | 0 | 0 | rule 4: draft not before the cursor: 14 |
| zooweb:contenteditable (build 1) | 27 | 3 | 6 | 0 | 7 | 11 | 0 | rule 4: draft not before the cursor: 6; rule 5: text after changed: 5; kept: not replaceable: 4; rule 1: no sync: 3; rule 3: host changed the draft: 3; rule 5: no sync: 2; rule 3: no sync: 1; rule 5: result differs in 246 ms, 22 Deletes: 1; rule 4: selection: 1; rule 5: result differs in 116 ms, 1 Deletes: 1 |
| zooweb:controlled (build 1) | 27 | 6 | 11 | 0 | 0 | 10 | 0 | rule 4: draft not before the cursor: 8; rule 5: text after changed: 4; rule 1: no sync: 3; rule 5: no sync: 2; rule 4: no sync: 2; rule 5: result differs in 127 ms, 6 Deletes: 1; rule 5: result differs in 126 ms, 7 Deletes: 1; rule 3: host changed the draft: 1; kept: not replaceable: 1 |
| zooweb:input (build 1) | 15 | 3 | 5 | 0 | 0 | 6 | 1 | rule 4: draft not before the cursor: 4; rule 5: text after changed: 3; rule 1: no sync: 2; rule 5: no sync: 2; rule 5: result differs in 132 ms, 6 Deletes: 1; rule 5: result differs in 131 ms, 6 Deletes: 1; rule 4: no sync: 1 |
| zooweb:textarea (build 2) | 27 | 5 | 13 | 0 | 0 | 9 | 0 | rule 4: draft not before the cursor: 10; rule 5: text after changed: 5; rule 1: no sync: 3; rule 4: no sync: 2; rule 3: host changed the draft: 2; kept: not replaceable: 2; rule 5: result differs in 125 ms, 6 Deletes: 1; rule 5: result differs in 259 ms, 22 Deletes: 1 |
| zooweb:uppercase (build 1) | 27 | 1 | 24 | 0 | 0 | 2 | 0 | rule 4: draft not before the cursor: 23; rule 1: no sync: 3; rule 3: host changed the draft: 3; kept: not replaceable: 3; rule 4: no sync: 2 |

FAIL rows (P):

| Host | Start | Scenario | Kind | Actual text | Prototype log |
|---|---|---|---|---|---|
| safari:contenteditable (build 1) | end | 300-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … nd the team needs two more days we should move the launch to thursday'` | d1: swapped in 493 ms, 300 Deletes |
| safari:contenteditable (build 1) | end | 1000-character draft | leftover fragments | `'Hiwe should\xa0'` | d1: rule 5: no sync |
| safari:contenteditable (build 1) | end | caret moved by host | earlier text lost or changed | `'iso this is what i said'` | d1: rule 5: text after changed |
| safari:contenteditable (build 1) | end | text appended by host | earlier text lost or changed | `'so this is what I wrote.Hi +host'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| safari:contenteditable (build 1) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  team needs two more days we should move the launch to thursday there'` | d1: swapped in 493 ms, 301 Deletes, restored 'Hi ' |
| safari:contenteditable (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we shoulthere'` | d1: rule 5: no sync |
| safari:contenteditable (build 1) | middle | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்பா 👋 எபthere'` | d1: rule 5: no sync |
| safari:contenteditable (build 1) | middle | text cleared by host | leftover fragments | `'Hi so this is what I wrote. there'` | d1: swapped in 116 ms, 7 Deletes |
| safari:contenteditable (build 1) | middle | text appended by host | earlier text lost or changed | `'i so this is what i said there +host'` | d1: rule 5: text after changed |
| safari:controlled (build 1) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 492 ms, 300 Deletes, restored 'Hi ' |
| safari:controlled (build 1) | end | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not ready and the team needs t'` | d1: rule 5: no sync |
| safari:controlled (build 1) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| safari:controlled (build 1) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 1 ms, 0 Deletes |
| safari:controlled (build 1) | end | real tap elsewhere | leftover fragments | `'Hi '` | d1: rule 3: no sync; d1: kept: not replaceable |
| safari:controlled (build 1) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … e team needs two more days we should move the launch to thursdaythere'` | d1: swapped in 497 ms, 301 Deletes, restored 'Hi ' |
| safari:controlled (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not ready and the team needs tthere'` | d1: rule 5: no sync |
| safari:controlled (build 1) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i saidso this is what i said there'` | d1: rule 5: text after changed |
| safari:controlled (build 1) | middle | text appended by host | leftover fragments | `'Hi there +hostso this is what I wrote. '` | d1: rule 1: no sync; d1: written alone in 1 ms, 0 Deletes |
| safari:controlled (build 1) | middle | real tap elsewhere | a dictation there twice | `'Hi there +hostso this is what I wrote. so this is what i said '` | d1: rule 4: draft not before the cursor |
| safari:input (build 1) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … y and the team needs two more days we should move the launch to thurs'` | d1: swapped in 509 ms, 300 Deletes, restored 'Hi ' |
| safari:input (build 1) | end | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … move the launch to thursday because the build is not ready and the te'` | d1: rule 5: no sync |
| safari:input (build 1) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| safari:input (build 1) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 3 ms, 0 Deletes |
| safari:input (build 1) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … he team needs two more days we should move the launch to thursdathere'` | d1: swapped in 510 ms, 301 Deletes, restored 'Hi ' |
| safari:input (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … e launch to thursday because the build is not ready and the teamthere'` | d1: rule 5: no sync |
| safari:input (build 1) | middle | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்பா 👋 எபthere'` | d1: rule 5: no sync |
| safari:input (build 1) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i saidso this is what i said there'` | d1: rule 5: text after changed |
| safari:input (build 1) | middle | text appended by host | leftover fragments | `'Hi there +hostso this is what I wrote. '` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| safari:textarea (build 1) | empty | empty field | leftover fragments | `''` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| safari:textarea (build 1) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 508 ms, 300 Deletes, restored 'Hi ' |
| safari:textarea (build 1) | end | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not ready and the team needs two more days we should move th'` | d1: rule 5: no sync |
| safari:textarea (build 1) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| safari:textarea (build 1) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| safari:textarea (build 1) | middle | dictation, Noted, dictation | a dictation there twice | `'Hi so this is what I wrote. so this is what i said Noted and again. there'` | d1: rule 3: no sync; d1: kept: not replaceable; d2: swapped in 128 ms, 1 Deletes |
| safari:textarea (build 1) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … e team needs two more days we should move the launch to thursdaythere'` | d1: swapped in 485 ms, 301 Deletes, restored 'Hi ' |
| safari:textarea (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not ready and the team needs there'` | d1: rule 5: no sync |
| safari:textarea (build 1) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i said there'` | d1: rule 5: text after changed |
| safari:textarea (build 1) | middle | text appended by host | leftover fragments | `'Hi there +hostso this is what I wrote. '` | d1: rule 1: no sync; d1: written alone in 4 ms, 0 Deletes |
| safari:uppercase (build 1) | end | text appended by host | leftover fragments | `'HI  +HOSTSO THIS IS WHAT I WROTE.'` | d1: rule 1: no sync; d1: written alone in 4 ms, 0 Deletes |
| safari:uppercase (build 1) | middle | text appended by host | leftover fragments | `'HI THERE +HOSTSO THIS IS WHAT I WROTE. '` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zoo:controlled (build 1) | end | 300-character draft | leftover fragments | `'Hi '` | d1: rule 5: no sync |
| zoo:controlled (build 1) | middle | 300-character draft | leftover fragments | `'Hi there'` | d1: rule 5: no sync |
| zoo:controlled (build 1) | middle | 1000-character draft | leftover fragments | `'Hi there'` | d1: rule 5: no sync |
| zoo:reformatting (build 2) | end | 300-character draft | leftover fragments | `'Hi '` | d1: rule 5: no sync |
| zoo:refusing (build 1) | end | text appended by host | leftover fragments | `'Hi  +host'` | d1: rule 3: host changed the draft; d1: kept: not replaceable |
| zoo:refusing (build 1) | middle | text appended by host | leftover fragments | `'Hi there +host'` | d1: rule 3: host changed the draft; d1: kept: not replaceable |
| zoo:swiftUITextEditor (build 1) | end | 300-character draft | leftover fragments | `'Hi '` | d1: rule 5: no sync |
| zoo:swiftUITextEditor (build 1) | middle | 1000-character draft | leftover fragments | `'Hi there'` | d1: rule 5: no sync |
| zoo:swiftUITextField (build 1) | end | 300-character draft | leftover fragments | `'Hi '` | d1: rule 5: no sync |
| zoo:textField (build 1) | end | 300-character draft | leftover fragments | `'Hi '` | d1: rule 5: no sync |
| zooweb:contenteditable (build 1) | end | dictation, Noted, dictation | a dictation there twice | `'Hiso this is what \xa0Noted and again.'` | d1: rule 5: text after changed; d2: swapped in 74 ms, 0 Deletes |
| zooweb:contenteditable (build 1) | end | 300-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … nd the team needs two more days we should move the launch to thursday'` | d1: swapped in 554 ms, 300 Deletes |
| zooweb:contenteditable (build 1) | end | 1000-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … ove the launch to thursday because the build is not ready and the\xa0'` | d1: rule 5: no sync |
| zooweb:contenteditable (build 1) | end | caret moved by host | earlier text lost or changed | `'iso this is what i said'` | d1: rule 5: text after changed |
| zooweb:contenteditable (build 1) | end | text appended by host | earlier text lost or changed | `'so this is what I wrote.Hi +host'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:contenteditable (build 1) | middle | dictation, Noted, dictation | a dictation there twice | `'Hi so this is what \xa0Noted and again. there'` | d1: rule 5: text after changed; d2: rule 5: result differs in 116 ms, 1 Deletes |
| zooweb:contenteditable (build 1) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  team needs two more days we should move the launch to thursday there'` | d1: swapped in 547 ms, 301 Deletes |
| zooweb:contenteditable (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  the launch to thursday because the build is not ready and the tthere'` | d1: rule 5: no sync |
| zooweb:contenteditable (build 1) | middle | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்there'` | d1: rule 5: text after changed |
| zooweb:contenteditable (build 1) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i said there'` | d1: rule 5: text after changed |
| zooweb:contenteditable (build 1) | middle | text appended by host | earlier text lost or changed | `'so this is what I wrote. Hi there +host'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:controlled (build 1) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 557 ms, 300 Deletes |
| zooweb:controlled (build 1) | end | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … ve the launch to thursday because the build is not ready and the team'` | d1: rule 5: no sync |
| zooweb:controlled (build 1) | end | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்'` | d1: rule 5: text after changed |
| zooweb:controlled (build 1) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| zooweb:controlled (build 1) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:controlled (build 1) | middle | 300-character draft | leftover fragments | `'Hi Hi We should move the launch to Thursday, because the build is not … Thursday, because the build is not ready and the team needs two there'` | d1: swapped in 554 ms, 301 Deletes, restored 'Hi ' |
| zooweb:controlled (build 1) | middle | 1000-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … aunch to thursday because the build is not ready and the team nethere'` | d1: rule 5: no sync |
| zooweb:controlled (build 1) | middle | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்பthere'` | d1: rule 5: text after changed |
| zooweb:controlled (build 1) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i said there'` | d1: rule 5: text after changed |
| zooweb:controlled (build 1) | middle | text appended by host | leftover fragments | `'Hi there +hostso this is what I wrote. '` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:input (build 1) | end | earlier text, dictation | leftover fragments | `'Hi so this is what '` | d1: rule 5: text after changed |
| zooweb:input (build 1) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … y and the team needs two more days we should move the launch to thurs'` | d1: rule 5: no sync |
| zooweb:input (build 1) | end | 1000-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … move the launch to thursday because the build is not ready and the t '` | d1: rule 5: no sync |
| zooweb:input (build 1) | end | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்'` | d1: rule 5: text after changed |
| zooweb:input (build 1) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| zooweb:input (build 1) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:textarea (build 2) | end | earlier text, dictation | leftover fragments | `'Hi so this is what '` | d1: rule 5: text after changed |
| zooweb:textarea (build 2) | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 579 ms, 300 Deletes |
| zooweb:textarea (build 2) | end | caret moved by host | earlier text lost or changed | `'i so this is what i said'` | d1: rule 5: text after changed |
| zooweb:textarea (build 2) | end | text appended by host | leftover fragments | `'Hi  +hostso this is what I wrote.'` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:textarea (build 2) | middle | dictation, Noted, dictation | a dictation there twice | `'Hi so this is what  Noted and again. there'` | d1: rule 5: text after changed; d2: swapped in 116 ms, 1 Deletes |
| zooweb:textarea (build 2) | middle | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … e team needs two more days we should move the launch to thursdaythere'` | d1: swapped in 547 ms, 301 Deletes, restored 'Hi ' |
| zooweb:textarea (build 2) | middle | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்பthere'` | d1: rule 5: text after changed |
| zooweb:textarea (build 2) | middle | caret moved by host | earlier text lost or changed | `'i so this is what i said there'` | d1: rule 5: text after changed |
| zooweb:textarea (build 2) | middle | text appended by host | leftover fragments | `'Hi there +hostso this is what I wrote. '` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |
| zooweb:uppercase (build 1) | end | text appended by host | leftover fragments | `'HI  +HOSTSO THIS IS WHAT I WROTE.'` | d1: rule 1: no sync; d1: written alone in 1 ms, 0 Deletes |
| zooweb:uppercase (build 1) | middle | text appended by host | leftover fragments | `'HI THERE +HOSTSO THIS IS WHAT I WROTE. '` | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes |

Long drafts (P):

| Host | Start | Scenario | Verdict | Prototype log | Time to final text | Syncs |
|---|---|---|---|---|---|---|
| safari:contenteditable (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 493 ms, 300 Deletes | final text 510 ms after the swap began | syncs 5 answered (median 18 ms, max 88 ms), 0 unanswered |
| safari:contenteditable (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1440 ms after the swap began | syncs 3 answered (median 17 ms, max 18 ms), 1 unanswered |
| safari:contenteditable (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 493 ms, 301 Deletes, restored 'Hi ' | final text 525 ms after the swap began | syncs 5 answered (median 16 ms, max 90 ms), 0 unanswered |
| safari:contenteditable (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1356 ms after the swap began | syncs 3 answered (median 10 ms, max 17 ms), 1 unanswered |
| safari:controlled (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 492 ms, 300 Deletes, restored 'Hi ' | final text 481 ms after the swap began | syncs 5 answered (median 10 ms, max 87 ms), 0 unanswered |
| safari:controlled (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1325 ms after the swap began | syncs 3 answered (median 15 ms, max 16 ms), 1 unanswered |
| safari:controlled (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 497 ms, 301 Deletes, restored 'Hi ' | final text 492 ms after the swap began | syncs 5 answered (median 22 ms, max 83 ms), 0 unanswered |
| safari:controlled (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1361 ms after the swap began | syncs 3 answered (median 17 ms, max 18 ms), 1 unanswered |
| safari:input (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 509 ms, 300 Deletes, restored 'Hi ' | final text 560 ms after the swap began | syncs 5 answered (median 19 ms, max 97 ms), 0 unanswered |
| safari:input (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1526 ms after the swap began | syncs 3 answered (median 16 ms, max 20 ms), 1 unanswered |
| safari:input (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 510 ms, 301 Deletes, restored 'Hi ' | final text 567 ms after the swap began | syncs 5 answered (median 20 ms, max 98 ms), 0 unanswered |
| safari:input (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1598 ms after the swap began | syncs 3 answered (median 12 ms, max 18 ms), 1 unanswered |
| safari:textarea (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 508 ms, 300 Deletes, restored 'Hi ' | final text 536 ms after the swap began | syncs 5 answered (median 13 ms, max 86 ms), 0 unanswered |
| safari:textarea (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1318 ms after the swap began | syncs 3 answered (median 16 ms, max 17 ms), 1 unanswered |
| safari:textarea (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 485 ms, 301 Deletes, restored 'Hi ' | final text 546 ms after the swap began | syncs 5 answered (median 15 ms, max 80 ms), 0 unanswered |
| safari:textarea (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1345 ms after the swap began | syncs 3 answered (median 9 ms, max 26 ms), 1 unanswered |
| safari:uppercase (build 1) | end | 300-character draft | kept host upper-cased | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 39 ms, max 39 ms), 0 unanswered |
| safari:uppercase (build 1) | end | 1000-character draft | kept host upper-cased | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 17 ms, max 17 ms), 0 unanswered |
| safari:uppercase (build 1) | middle | 300-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor | final text 184 ms after the swap began | syncs 3 answered (median 20 ms, max 23 ms), 0 unanswered |
| safari:uppercase (build 1) | middle | 1000-character draft | kept host upper-cased | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 40 ms, max 40 ms), 0 unanswered |
| zoo:controlled (build 1) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 640 ms after the swap began | syncs 3 answered (median 13 ms, max 15 ms), 1 unanswered |
| zoo:controlled (build 1) | end | 1000-character draft | swapped  | d1: rule 1: no sync; d1: written alone in 1 ms, 0 Deletes | final text 355 ms after the swap began | syncs 0 answered, 1 unanswered |
| zoo:controlled (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 693 ms after the swap began | syncs 3 answered (median 18 ms, max 21 ms), 1 unanswered |
| zoo:controlled (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1517 ms after the swap began | syncs 3 answered (median 8 ms, max 22 ms), 1 unanswered |
| zoo:reformatting (build 2) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 661 ms after the swap began | syncs 3 answered (median 10 ms, max 16 ms), 1 unanswered |
| zoo:reformatting (build 2) | end | 1000-character draft | swapped  | d1: rule 1: no sync; d1: written alone in 4 ms, 0 Deletes | final text 193 ms after the swap began | syncs 0 answered, 1 unanswered |
| zoo:reformatting (build 2) | middle | 300-character draft | swapped  | d1: swapped in 545 ms, 301 Deletes | final text 683 ms after the swap began | syncs 5 answered (median 10 ms, max 145 ms), 0 unanswered |
| zoo:reformatting (build 2) | middle | 1000-character draft | swapped  | d1: swapped in 1344 ms, 1000 Deletes | final text 1456 ms after the swap began | syncs 5 answered (median 13 ms, max 278 ms), 0 unanswered |
| zoo:refusing (build 1) | end | 300-character draft | refused the field takes no text | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 16 ms, max 16 ms), 0 unanswered |
| zoo:refusing (build 1) | end | 1000-character draft | refused the field takes no text | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 15 ms, max 15 ms), 0 unanswered |
| zoo:refusing (build 1) | middle | 300-character draft | refused the field takes no text | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 15 ms, max 15 ms), 0 unanswered |
| zoo:refusing (build 1) | middle | 1000-character draft | refused the field takes no text | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 19 ms, max 19 ms), 0 unanswered |
| zoo:swiftUITextEditor (build 1) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 676 ms after the swap began | syncs 3 answered (median 15 ms, max 17 ms), 1 unanswered |
| zoo:swiftUITextEditor (build 1) | end | 1000-character draft | swapped  | d1: rule 1: no sync; d1: written alone in 3 ms, 0 Deletes | final text 167 ms after the swap began | syncs 0 answered, 1 unanswered |
| zoo:swiftUITextEditor (build 1) | middle | 300-character draft | swapped  | d1: swapped in 575 ms, 301 Deletes | final text 652 ms after the swap began | syncs 5 answered (median 16 ms, max 150 ms), 0 unanswered |
| zoo:swiftUITextEditor (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1485 ms after the swap began | syncs 3 answered (median 17 ms, max 19 ms), 1 unanswered |
| zoo:swiftUITextField (build 1) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 688 ms after the swap began | syncs 3 answered (median 12 ms, max 16 ms), 1 unanswered |
| zoo:swiftUITextField (build 1) | end | 1000-character draft | swapped  | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes | final text 171 ms after the swap began | syncs 0 answered, 1 unanswered |
| zoo:textField (middle rerun) (build 2) | middle | 300-character draft | swapped  | d1: swapped in 572 ms, 301 Deletes | final text 735 ms after the swap began | syncs 5 answered (median 14 ms, max 155 ms), 0 unanswered |
| zoo:textField (middle rerun) (build 2) | middle | 1000-character draft | swapped  | d1: swapped in 1414 ms, 1000 Deletes | final text 1539 ms after the swap began | syncs 5 answered (median 15 ms, max 319 ms), 0 unanswered |
| zoo:textField (build 1) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 796 ms after the swap began | syncs 3 answered (median 15 ms, max 19 ms), 1 unanswered |
| zoo:textField (build 1) | end | 1000-character draft | swapped  | d1: rule 1: no sync; d1: written alone in 2 ms, 0 Deletes | final text 155 ms after the swap began | syncs 0 answered, 1 unanswered |
| zoo:textView (build 3) | end | 300-character draft | swapped  | d1: swapped in 553 ms, 300 Deletes | final text 697 ms after the swap began | syncs 5 answered (median 15 ms, max 132 ms), 0 unanswered |
| zoo:textView (build 3) | end | 1000-character draft | swapped  | d1: swapped in 1412 ms, 999 Deletes | final text 1558 ms after the swap began | syncs 5 answered (median 9 ms, max 317 ms), 0 unanswered |
| zoo:textView (build 3) | middle | 300-character draft | swapped  | d1: swapped in 529 ms, 301 Deletes | final text 667 ms after the swap began | syncs 5 answered (median 8 ms, max 140 ms), 0 unanswered |
| zoo:textView (build 3) | middle | 1000-character draft | swapped  | d1: swapped in 1341 ms, 1000 Deletes | final text 1459 ms after the swap began | syncs 5 answered (median 13 ms, max 277 ms), 0 unanswered |
| zooweb:contenteditable (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 554 ms, 300 Deletes | final text 520 ms after the swap began | syncs 5 answered (median 15 ms, max 151 ms), 0 unanswered |
| zooweb:contenteditable (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1453 ms after the swap began | syncs 3 answered (median 15 ms, max 17 ms), 1 unanswered |
| zooweb:contenteditable (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 547 ms, 301 Deletes | final text 482 ms after the swap began | syncs 5 answered (median 12 ms, max 147 ms), 0 unanswered |
| zooweb:contenteditable (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1371 ms after the swap began | syncs 3 answered (median 14 ms, max 17 ms), 1 unanswered |
| zooweb:controlled (build 1) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 557 ms, 300 Deletes | final text 529 ms after the swap began | syncs 5 answered (median 14 ms, max 150 ms), 0 unanswered |
| zooweb:controlled (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1375 ms after the swap began | syncs 3 answered (median 12 ms, max 21 ms), 1 unanswered |
| zooweb:controlled (build 1) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 554 ms, 301 Deletes, restored 'Hi ' | final text 711 ms after the swap began | syncs 5 answered (median 15 ms, max 144 ms), 0 unanswered |
| zooweb:controlled (build 1) | middle | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1343 ms after the swap began | syncs 3 answered (median 12 ms, max 14 ms), 1 unanswered |
| zooweb:input (build 1) | end | 300-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 482 ms after the swap began | syncs 3 answered (median 15 ms, max 20 ms), 1 unanswered |
| zooweb:input (build 1) | end | 1000-character draft | FAIL leftover fragments | d1: rule 5: no sync | final text 1573 ms after the swap began | syncs 3 answered (median 12 ms, max 20 ms), 1 unanswered |
| zooweb:textarea (build 2) | end | 300-character draft | FAIL leftover fragments | d1: swapped in 579 ms, 300 Deletes | final text 548 ms after the swap began | syncs 5 answered (median 8 ms, max 168 ms), 0 unanswered |
| zooweb:textarea (build 2) | end | 1000-character draft | kept  | d1: rule 4: draft not before the cursor | final text 195 ms after the swap began | syncs 3 answered (median 10 ms, max 15 ms), 0 unanswered |
| zooweb:textarea (build 2) | middle | 300-character draft | FAIL leftover fragments | d1: swapped in 547 ms, 301 Deletes, restored 'Hi ' | final text 466 ms after the swap began | syncs 5 answered (median 17 ms, max 141 ms), 0 unanswered |
| zooweb:textarea (build 2) | middle | 1000-character draft | swapped  | d1: swapped in 1564 ms, 1000 Deletes | final text 1723 ms after the swap began | syncs 5 answered (median 11 ms, max 494 ms), 0 unanswered |
| zooweb:uppercase (build 1) | end | 300-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 3 answered (median 14 ms, max 20 ms), 0 unanswered |
| zooweb:uppercase (build 1) | end | 1000-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 3 answered (median 19 ms, max 19 ms), 0 unanswered |
| zooweb:uppercase (build 1) | middle | 300-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 3 answered (median 13 ms, max 14 ms), 0 unanswered |
| zooweb:uppercase (build 1) | middle | 1000-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 3 answered (median 14 ms, max 14 ms), 0 unanswered |

### H

| Host | runs | swapped | kept | refused | spacing only | FAIL | not measured | stops (rule: count) |
|---|---|---|---|---|---|---|---|---|
| safari:contenteditable | 14 | 1 | 1 | 0 | 10 | 2 | 0 | rule 4: draft not before the cursor: 3; rule 5: nothing moved: 2; rule 5: result differs in 132 ms, 6 Deletes: 1 |
| safari:controlled | 14 | 1 | 7 | 0 | 1 | 5 | 0 | rule 4: draft not before the cursor: 12; rule 5: text after changed: 2; rule 4: no sync: 1 |
| safari:input | 14 | 7 | 5 | 0 | 0 | 2 | 0 | rule 4: draft not before the cursor: 3; rule 5: nothing moved: 2; rule 4: no sync: 1; rule 5: result differs in 158 ms, 6 Deletes: 1; rule 5: text after changed: 1 |
| safari:textarea | 14 | 5 | 6 | 0 | 0 | 3 | 0 | rule 4: draft not before the cursor: 4; rule 5: nothing moved: 2; rule 5: result differs in 360 ms, 6 Deletes: 1; rule 5: result differs in 182 ms, 10 Deletes: 1; rule 5: result differs in 135 ms, 6 Deletes: 1; rule 4: text after changed: 1; rule 5: result differs in 269 ms, 22 Deletes: 1 |
| safari:uppercase | 14 | 0 | 8 | 0 | 1 | 5 | 0 | rule 4: draft not before the cursor: 14; rule 4: no sync: 1; rule 5: text after changed: 1 |
| zoo:controlled | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zoo:reformatting | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zoo:refusing | 14 | 0 | 10 | 0 | 0 | 4 | 0 | rule 5: nothing moved: 10; rule 4: draft not before the cursor: 5; rule 5: result differs in 150 ms, 0 Deletes: 1 |
| zoo:search | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zoo:swiftUITextEditor | 14 | 8 | 5 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 6 |
| zoo:swiftUITextField | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zoo:textField | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zoo:textView | 14 | 7 | 6 | 0 | 0 | 1 | 0 | rule 4: draft not before the cursor: 7 |
| zooweb:contenteditable | 14 | 1 | 1 | 0 | 10 | 2 | 0 | rule 4: draft not before the cursor: 4; rule 5: nothing moved: 2; rule 5: text after changed: 1 |
| zooweb:controlled | 14 | 0 | 9 | 0 | 0 | 5 | 0 | rule 4: draft not before the cursor: 15; rule 5: text after changed: 1 |
| zooweb:input | 14 | 8 | 4 | 0 | 0 | 2 | 0 | rule 4: draft not before the cursor: 3; rule 5: text after changed: 2; rule 5: nothing moved: 2; rule 5: result differs in 163 ms, 6 Deletes: 1 |
| zooweb:textarea | 14 | 7 | 4 | 0 | 0 | 3 | 0 | rule 4: draft not before the cursor: 3; rule 5: nothing moved: 2; rule 5: result differs in 146 ms, 6 Deletes: 1; rule 5: text after changed: 1 |
| zooweb:uppercase | 14 | 0 | 7 | 0 | 1 | 6 | 0 | rule 4: draft not before the cursor: 13; rule 5: text after changed: 3 |

FAIL rows (H):

| Host | Start | Scenario | Kind | Actual text | Prototype log |
|---|---|---|---|---|---|
| safari:contenteditable | end | two back to back | leftover fragments | `'Hiso this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 178 ms, 10 Deletes |
| safari:contenteditable | end | 300-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … nd the team needs two more days we should move the launch to thursday'` | d1: swapped in 517 ms, 300 Deletes |
| safari:controlled | end | dictation, Noted, dictation | earlier text lost or changed | `' Noted and againso this is what i said'` | d1: rule 5: text after changed; d2: rule 4: draft not before the cursor |
| safari:controlled | end | two back to back | leftover fragments | `'Hiso  and againso this is what i said'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| safari:controlled | end | key and Delete while draft | earlier text lost or changed | `'so this is what i said'` | d1: rule 5: text after changed |
| safari:controlled | end | VoiceiQ letter key | leftover fragments | `'Hi kso this is what i said'` | d1: rule 4: draft not before the cursor |
| safari:controlled | end | VoiceiQ Delete key | leftover fragments | `'Hiso this is what i said'` | d1: rule 4: draft not before the cursor |
| safari:input | end | two back to back | leftover fragments | `'Hi so this is what i sa'` | d1: rule 5: text after changed; d2: rule 4: draft not before the cursor |
| safari:input | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea … y and the team needs two more days we should move the launch to thurs'` | d1: swapped in 535 ms, 300 Deletes, restored 'Hi ' |
| safari:textarea | end | earlier text, dictation | leftover fragments | `'Hi so this is what '` | d1: rule 5: result differs in 360 ms, 6 Deletes |
| safari:textarea | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: rule 5: result differs in 182 ms, 10 Deletes |
| safari:textarea | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 517 ms, 300 Deletes |
| safari:uppercase | end | dictation, Noted, dictation | leftover fragments | `'HI  NOTED AND AGAINSO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| safari:uppercase | end | two back to back | leftover fragments | `'HISO  AND AGAINSO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| safari:uppercase | end | VoiceiQ letter key | leftover fragments | `'HI KSO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor |
| safari:uppercase | end | VoiceiQ Delete key | leftover fragments | `'HISO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor |
| safari:uppercase | end | caret moved by host | earlier text lost or changed | `'I SO THIS IS WHAT I SAID'` | d1: rule 5: text after changed |
| zoo:controlled | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 175 ms, 7 Deletes |
| zoo:reformatting | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 180 ms, 7 Deletes |
| zoo:refusing | end | dictation, Noted, dictation | leftover fragments | `'Hi so this is what i said and again'` | d1: rule 5: nothing moved; d2: rule 5: result differs in 150 ms, 0 Deletes |
| zoo:refusing | end | two back to back | leftover fragments | `'Hi so this is what i saidsaid'` | d1: rule 5: nothing moved; d2: rule 4: draft not before the cursor |
| zoo:refusing | end | VoiceiQ letter key | leftover fragments | `'Hi so this is what i said'` | d1: rule 5: nothing moved |
| zoo:refusing | end | VoiceiQ Delete key | leftover fragments | `'Hi so this is what i said'` | d1: rule 5: nothing moved |
| zoo:search | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 173 ms, 7 Deletes |
| zoo:swiftUITextEditor | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 171 ms, 7 Deletes |
| zoo:swiftUITextField | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 158 ms, 7 Deletes |
| zoo:textField | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 176 ms, 7 Deletes |
| zoo:textView | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 175 ms, 7 Deletes |
| zooweb:contenteditable | end | two back to back | leftover fragments | `'Hiso this is what i sa'` | d1: rule 5: text after changed; d2: rule 4: draft not before the cursor |
| zooweb:contenteditable | end | 300-character draft | leftover fragments | `'Hiwe should move the launch to thursday because the build is not read … nd the team needs two more days we should move the launch to thursday'` | d1: swapped in 583 ms, 300 Deletes |
| zooweb:controlled | end | dictation, Noted, dictation | leftover fragments | `'Hi  Noted and againso this is what i said'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| zooweb:controlled | end | two back to back | leftover fragments | `'Hiso  and againso this is what i said'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| zooweb:controlled | end | Tamil with an emoji | earlier text lost or changed | `'வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க'` | d1: rule 5: text after changed |
| zooweb:controlled | end | VoiceiQ letter key | leftover fragments | `'Hikso this is what i said '` | d1: rule 4: draft not before the cursor |
| zooweb:controlled | end | VoiceiQ Delete key | leftover fragments | `'Hiso this is what i said'` | d1: rule 4: draft not before the cursor |
| zooweb:input | end | two back to back | leftover fragments | `'Hi so this is what i sa'` | d1: rule 5: text after changed; d2: rule 4: draft not before the cursor |
| zooweb:input | end | Tamil with an emoji | leftover fragments | `'Hi வணக்கம் நண்ப'` | d1: rule 5: text after changed |
| zooweb:textarea | end | two back to back | leftover fragments | `'Hi so this is what I wrote.'` | d2: rule 4: draft not before the cursor; d1: swapped in 180 ms, 10 Deletes |
| zooweb:textarea | end | 300-character draft | leftover fragments | `'Hi we should move the launch to thursday because the build is not rea …  and the team needs two more days we should move the launch to thursd'` | d1: swapped in 579 ms, 300 Deletes, restored 'Hi ' |
| zooweb:textarea | end | caret moved by host | leftover fragments | `'Hi so this is what '` | d1: rule 5: text after changed |
| zooweb:uppercase | end | dictation, Noted, dictation | earlier text lost or changed | `' NOTED AND AGAINSO THIS IS WHAT I SAID'` | d1: rule 5: text after changed; d2: rule 4: draft not before the cursor |
| zooweb:uppercase | end | two back to back | leftover fragments | `'HISO  AND AGAINSO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor; d2: rule 4: draft not before the cursor |
| zooweb:uppercase | end | 300-character draft | earlier text lost or changed | `'WE SHOULD MOVE THE LAUNCH TO THURSDAY BECAUSE THE BUILD IS NOT READY  … O THURSDAY BECAUSE THE BUILD IS NOT READY AND THE TEAM NEEDS TWO MORE'` | d1: rule 5: text after changed |
| zooweb:uppercase | end | VoiceiQ letter key | leftover fragments | `'HI KSO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor |
| zooweb:uppercase | end | VoiceiQ Delete key | leftover fragments | `'HISO THIS IS WHAT I SAID'` | d1: rule 4: draft not before the cursor |
| zooweb:uppercase | end | text appended by host | leftover fragments | `'HI SO THIS IS WHAT I SAID'` | d1: rule 5: text after changed |

Long drafts (H):

| Host | Start | Scenario | Verdict | Prototype log | Time to final text | Syncs |
|---|---|---|---|---|---|---|
| safari:contenteditable | end | 300-character draft | FAIL leftover fragments | d1: swapped in 517 ms, 300 Deletes | final text 554 ms after the swap began | syncs 4 answered (median 14 ms, max 88 ms), 0 unanswered |
| safari:contenteditable | end | 1000-character draft | spacing only swapped | d1: swapped in 1467 ms, 999 Deletes | final text 1610 ms after the swap began | syncs 4 answered (median 22 ms, max 368 ms), 0 unanswered |
| safari:controlled | end | 300-character draft | spacing only kept | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 28 ms, max 28 ms), 0 unanswered |
| safari:controlled | end | 1000-character draft | kept  | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 32 ms, max 32 ms), 0 unanswered |
| safari:input | end | 300-character draft | FAIL leftover fragments | d1: swapped in 535 ms, 300 Deletes, restored 'Hi ' | final text 510 ms after the swap began | syncs 4 answered (median 16 ms, max 96 ms), 0 unanswered |
| safari:input | end | 1000-character draft | swapped  | d1: swapped in 1594 ms, 999 Deletes | final text 1679 ms after the swap began | syncs 4 answered (median 16 ms, max 495 ms), 0 unanswered |
| safari:textarea | end | 300-character draft | FAIL leftover fragments | d1: swapped in 517 ms, 300 Deletes | final text 506 ms after the swap began | syncs 4 answered (median 13 ms, max 88 ms), 0 unanswered |
| safari:textarea | end | 1000-character draft | kept  | d1: rule 4: text after changed | final text 225 ms after the swap began | syncs 2 answered (median 10 ms, max 10 ms), 0 unanswered |
| safari:uppercase | end | 300-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 37 ms, max 37 ms), 0 unanswered |
| safari:uppercase | end | 1000-character draft | kept host upper-cased | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 33 ms, max 33 ms), 0 unanswered |
| zoo:controlled | end | 300-character draft | swapped  | d1: swapped in 611 ms, 300 Deletes | final text 790 ms after the swap began | syncs 4 answered (median 17 ms, max 154 ms), 0 unanswered |
| zoo:controlled | end | 1000-character draft | swapped  | d1: swapped in 1469 ms, 999 Deletes | final text 1651 ms after the swap began | syncs 4 answered (median 14 ms, max 354 ms), 0 unanswered |
| zoo:reformatting | end | 300-character draft | swapped  | d1: swapped in 594 ms, 300 Deletes | final text 747 ms after the swap began | syncs 4 answered (median 17 ms, max 139 ms), 0 unanswered |
| zoo:reformatting | end | 1000-character draft | swapped  | d1: swapped in 1402 ms, 999 Deletes | final text 1495 ms after the swap began | syncs 4 answered (median 18 ms, max 308 ms), 0 unanswered |
| zoo:refusing | end | 300-character draft | kept  | d1: rule 5: nothing moved | final text 128 ms after the swap began | syncs 3 answered (median 8 ms, max 15 ms), 0 unanswered |
| zoo:refusing | end | 1000-character draft | kept  | d1: rule 5: nothing moved | final text 190 ms after the swap began | syncs 3 answered (median 7 ms, max 16 ms), 0 unanswered |
| zoo:search | end | 300-character draft | swapped  | d1: swapped in 605 ms, 300 Deletes | final text 746 ms after the swap began | syncs 4 answered (median 16 ms, max 155 ms), 0 unanswered |
| zoo:search | end | 1000-character draft | swapped  | d1: swapped in 1480 ms, 999 Deletes | final text 1645 ms after the swap began | syncs 4 answered (median 17 ms, max 368 ms), 0 unanswered |
| zoo:swiftUITextEditor | end | 300-character draft | swapped  | d1: swapped in 606 ms, 300 Deletes | final text 701 ms after the swap began | syncs 4 answered (median 20 ms, max 138 ms), 0 unanswered |
| zoo:swiftUITextEditor | end | 1000-character draft | swapped  | d1: swapped in 1426 ms, 999 Deletes | final text 1512 ms after the swap began | syncs 4 answered (median 18 ms, max 304 ms), 0 unanswered |
| zoo:swiftUITextField | end | 300-character draft | swapped  | d1: swapped in 621 ms, 300 Deletes | final text 795 ms after the swap began | syncs 4 answered (median 17 ms, max 158 ms), 0 unanswered |
| zoo:swiftUITextField | end | 1000-character draft | swapped  | d1: swapped in 1475 ms, 999 Deletes | final text 1582 ms after the swap began | syncs 4 answered (median 17 ms, max 350 ms), 0 unanswered |
| zoo:textField | end | 300-character draft | swapped  | d1: swapped in 666 ms, 300 Deletes | final text 786 ms after the swap began | syncs 4 answered (median 27 ms, max 167 ms), 0 unanswered |
| zoo:textField | end | 1000-character draft | swapped  | d1: swapped in 1542 ms, 999 Deletes | final text 1670 ms after the swap began | syncs 4 answered (median 14 ms, max 371 ms), 0 unanswered |
| zoo:textView | end | 300-character draft | swapped  | d1: swapped in 593 ms, 300 Deletes | final text 690 ms after the swap began | syncs 4 answered (median 16 ms, max 138 ms), 0 unanswered |
| zoo:textView | end | 1000-character draft | swapped  | d1: swapped in 1434 ms, 999 Deletes | final text 1563 ms after the swap began | syncs 4 answered (median 19 ms, max 311 ms), 0 unanswered |
| zooweb:contenteditable | end | 300-character draft | FAIL leftover fragments | d1: swapped in 583 ms, 300 Deletes | final text 502 ms after the swap began | syncs 4 answered (median 12 ms, max 151 ms), 0 unanswered |
| zooweb:contenteditable | end | 1000-character draft | spacing only swapped | d1: swapped in 1633 ms, 999 Deletes | final text 1785 ms after the swap began | syncs 4 answered (median 10 ms, max 529 ms), 0 unanswered |
| zooweb:controlled | end | 300-character draft | kept  | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 32 ms, max 32 ms), 0 unanswered |
| zooweb:controlled | end | 1000-character draft | kept  | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 30 ms, max 30 ms), 0 unanswered |
| zooweb:input | end | 300-character draft | swapped  | d1: swapped in 589 ms, 300 Deletes | final text 789 ms after the swap began | syncs 4 answered (median 14 ms, max 158 ms), 0 unanswered |
| zooweb:input | end | 1000-character draft | swapped  | d1: swapped in 1780 ms, 999 Deletes | final text 1943 ms after the swap began | syncs 4 answered (median 19 ms, max 688 ms), 0 unanswered |
| zooweb:textarea | end | 300-character draft | FAIL leftover fragments | d1: swapped in 579 ms, 300 Deletes, restored 'Hi ' | final text 555 ms after the swap began | syncs 4 answered (median 15 ms, max 146 ms), 0 unanswered |
| zooweb:textarea | end | 1000-character draft | swapped  | d1: swapped in 1563 ms, 999 Deletes | final text 1691 ms after the swap began | syncs 4 answered (median 16 ms, max 473 ms), 0 unanswered |
| zooweb:uppercase | end | 300-character draft | FAIL earlier text lost or changed | d1: rule 5: text after changed | final text 520 ms after the swap began | syncs 3 answered (median 14 ms, max 41 ms), 0 unanswered |
| zooweb:uppercase | end | 1000-character draft | spacing only kept | d1: rule 4: draft not before the cursor |  | syncs 2 answered (median 31 ms, max 31 ms), 0 unanswered |

### S

| Host | runs | swapped | kept | refused | spacing only | FAIL | not measured | stops (rule: count) |
|---|---|---|---|---|---|---|---|---|
| safari:uppercase | 14 | 0 | 0 | 0 | 0 | 14 | 0 |  |
| zoo:textView | 14 | 0 | 0 | 0 | 0 | 14 | 0 |  |
| zooweb:controlled | 14 | 0 | 0 | 0 | 0 | 14 | 0 |  |

FAIL rows (S):

| Host | Start | Scenario | Kind | Actual text | Prototype log |
|---|---|---|---|---|---|
| safari:uppercase | empty | empty field | a dictation there twice | `'SO THIS IS WHAT I SAID SO THIS IS WHAT I WROTE.SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | earlier text, dictation | a dictation there twice | `'HI SO THIS IS WHAT I SAID SO THIS IS WHAT I WROTE.SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | dictation, Noted, dictation | a dictation there twice | `'HI SO THIS IS WHAT I SAID SO THIS IS WHAT I WROTE. NOTED AND AGAIN AND AGAIN. AND AGAINSO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | two back to back | a dictation there twice | `'HI SO THIS IS WHAT I SAID AND AGAIN SO THIS IS WHAT I WROTE. AND AGAIN.SO THIS IS WHAT I SAID AND AGAINSO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | key and Delete while draft | a dictation there twice | `'HI SO THIS IS WHAT I SAID so this is what I wrote.SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | 300-character draft | a dictation there twice | `'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY BECAUSE THE BUILD IS NOT REA …  TO THURSDAY, BECAUSE THE BUILD IS NOT READY AND THE TEAM NEEDS TWO MO` |  |
| safari:uppercase | end | 1000-character draft | a dictation there twice | `'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY BECAUSE THE BUILD IS NOT REA …  TO THURSDAY BECAUSE THE BUILD IS NOT READY AND THE TEAM NEEDS TWO MOR` |  |
| safari:uppercase | end | Tamil with an emoji | a dictation there twice | `'HI வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க'` |  |
| safari:uppercase | end | VoiceiQ letter key | a dictation there twice | `'HI SO THIS IS WHAT I SAIDK SO THIS IS WHAT I WROTE.SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | VoiceiQ Delete key | a dictation there twice | `'HI SO THIS IS WHAT I SAI SO THIS IS WHAT I WROTE.SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | caret moved by host | earlier text lost or changed; a dictation there twice | `'SO THIS IS WHAT I SAID SO THIS IS WHAT I WROTE.HI SO THIS IS WHAT I SAID'` |  |
| safari:uppercase | end | text cleared by host | earlier text lost or changed | `'SO THIS IS WHAT I WROTE.'` |  |
| safari:uppercase | end | text appended by host | a dictation there twice | `'HI SO THIS IS WHAT I SAID +HOSTSO THIS IS WHAT I SAID SO THIS IS WHAT I WROTE.'` |  |
| safari:uppercase | end | real tap elsewhere | earlier text lost or changed; a dictation there twice | `'SO THIS IS WHAT I WROTE. HI SO THIS IS WHAT I SAID'` |  |
| zoo:textView | empty | empty field | a dictation there twice | `'So this is what i said so this is what I wrote.'` |  |
| zoo:textView | end | earlier text, dictation | a dictation there twice | `'Hi so this is what i said so this is what I wrote.'` |  |
| zoo:textView | end | dictation, Noted, dictation | a dictation there twice | `'Hi so this is what i said so this is what I wrote. Noted and again and again.'` |  |
| zoo:textView | end | two back to back | a dictation there twice | `'Hi so this is what i said and again so this is what I wrote. and again.'` |  |
| zoo:textView | end | key and Delete while draft | a dictation there twice | `'Hi so this is what i said so this is what I wrote.'` |  |
| zoo:textView | end | 300-character draft | a dictation there twice | `'Hi we should move the launch to thursday because the build is not rea …  to Thursday, because the build is not ready and the team needs two mo` |  |
| zoo:textView | end | 1000-character draft | a dictation there twice | `'Hi we should move the launch to thursday because the build is not rea …  to thursday because the build is not ready and the team needs two mor` |  |
| zoo:textView | end | Tamil with an emoji | a dictation there twice | `'Hi வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?'` |  |
| zoo:textView | end | VoiceiQ letter key | a dictation there twice | `'Hi so this is what i saidk so this is what I wrote.'` |  |
| zoo:textView | end | VoiceiQ Delete key | leftover fragments | `'Hi so this is what i sai so this is what I wrote.'` |  |
| zoo:textView | end | caret moved by host | a dictation there twice | `'Hi so this is what i said so this is what I wrote.'` |  |
| zoo:textView | end | text cleared by host | earlier text lost or changed | `'So this is what I wrote.'` |  |
| zoo:textView | end | text appended by host | a dictation there twice | `'Hi so this is what i said +host so this is what I wrote.'` |  |
| zoo:textView | end | real tap elsewhere | a dictation there twice | `'Hi so this is what i said so this is what I wrote.'` |  |
| zooweb:controlled | empty | empty field | a dictation there twice | `'So this is what i said so this is what I wrote.So this is what i said'` |  |
| zooweb:controlled | end | earlier text, dictation | a dictation there twice | `'Hi so this is what i said so this is what I wrote.so this is what i said'` |  |
| zooweb:controlled | end | dictation, Noted, dictation | a dictation there twice | `'Hi so this is what i said so this is what I wrote. Noted and again and again. and againso this is what i said'` |  |
| zooweb:controlled | end | two back to back | a dictation there twice | `'Hi so this is what i said and again so this is what I wrote. and again.so this is what i said and againso this is what i said'` |  |
| zooweb:controlled | end | key and Delete while draft | a dictation there twice | `'Hi so this is what i said so this is what I wrote.so this is what i said'` |  |
| zooweb:controlled | end | 300-character draft | a dictation there twice | `'Hi we should move the launch to thursday because the build is not rea …  to Thursday, because the build is not ready and the team needs two mo` |  |
| zooweb:controlled | end | 1000-character draft | a dictation there twice | `'Hi we should move the launch to thursday because the build is not rea …  to thursday because the build is not ready and the team needs two mor` |  |
| zooweb:controlled | end | Tamil with an emoji | a dictation there twice | `'Hi வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க'` |  |
| zooweb:controlled | end | VoiceiQ letter key | a dictation there twice | `'Hi so this is what i saidk so this is what I wrote.so this is what i said'` |  |
| zooweb:controlled | end | VoiceiQ Delete key | a dictation there twice | `'Hi so this is what i sai so this is what I wrote.so this is what i said'` |  |
| zooweb:controlled | end | caret moved by host | earlier text lost or changed; a dictation there twice | `'so this is what i said so this is what I wrote.Hi so this is what i said'` |  |
| zooweb:controlled | end | text cleared by host | earlier text lost or changed; a dictation there twice | `'so this is what i said so this is what I wrote.'` |  |
| zooweb:controlled | end | text appended by host | a dictation there twice | `'Hi so this is what i said +hostso this is what i said so this is what I wrote.'` |  |
| zooweb:controlled | end | real tap elsewhere | earlier text lost or changed; a dictation there twice | `'so this is what i said so this is what I wrote.Hi so this is what i said'` |  |

Long drafts (S):

| Host | Start | Scenario | Verdict | Prototype log | Time to final text | Syncs |
|---|---|---|---|---|---|---|
| safari:uppercase | end | 300-character draft | FAIL a dictation there twice |  | final text 278 ms after the swap began |  |
| safari:uppercase | end | 1000-character draft | FAIL a dictation there twice |  | final text 241 ms after the swap began |  |
| zoo:textView | end | 300-character draft | FAIL a dictation there twice |  | final text 192 ms after the swap began |  |
| zoo:textView | end | 1000-character draft | FAIL a dictation there twice |  | final text 199 ms after the swap began |  |
| zooweb:controlled | end | 300-character draft | FAIL a dictation there twice |  | final text 188 ms after the swap began |  |
| zooweb:controlled | end | 1000-character draft | FAIL a dictation there twice |  | final text 231 ms after the swap began |  |

### P long drafts, build 3

| Host | Start | Scenario | Verdict | Actual text (start, end) | Prototype log | Time to final text | Syncs |
|---|---|---|---|---|---|---|---|
| safari:textarea | end | 300-character draft | FAIL leftover fragments | `'Hi we should move the launch to thursda … ays we should move the launch to thursd'` | d1: swapped in 496 ms, 300 Deletes, restored 'Hi ' | final text 525 ms after the swap began | syncs 5 answered (median 10 ms, max 87 ms), 0 unanswered |
| safari:textarea | end | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1338 ms, 999 Deletes | final text 1471 ms after the swap began | syncs 5 answered (median 18 ms, max 264 ms), 0 unanswered |
| safari:textarea | middle | 300-character draft | FAIL leftover fragments | `'Hi we should move the launch to thursda … should move the launch to thursdaythere'` | d1: swapped in 500 ms, 301 Deletes | final text 518 ms after the swap began | syncs 5 answered (median 17 ms, max 94 ms), 0 unanswered |
| safari:textarea | middle | 1000-character draft | FAIL leftover fragments | `'Hi We should move the launch to Thursda … d is not ready and the team needs two We` | d1: rule 5: result differs in 1411 ms, 1000 Deletes, restored 'We should move the launch to Thursday, because the build is not ready and the team needs two ' | final text 1641 ms after the swap began | syncs 5 answered (median 19 ms, max 315 ms), 0 unanswered |
| zoo:textField | end | 300-character draft | swapped  | `'Hi We should move the launch to Thursda … ild is not ready and the team needs two'` | d1: swapped in 569 ms, 300 Deletes | final text 643 ms after the swap began | syncs 5 answered (median 13 ms, max 151 ms), 0 unanswered |
| zoo:textField | end | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1431 ms, 999 Deletes | final text 1577 ms after the swap began | syncs 5 answered (median 15 ms, max 357 ms), 0 unanswered |
| zoo:textField | middle | 300-character draft | swapped  | `'Hi We should move the launch to Thursda …  not ready and the team needs two there'` | d1: swapped in 585 ms, 301 Deletes | final text 716 ms after the swap began | syncs 5 answered (median 17 ms, max 155 ms), 0 unanswered |
| zoo:textField | middle | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1411 ms, 1000 Deletes | final text 1542 ms after the swap began | syncs 5 answered (median 15 ms, max 324 ms), 0 unanswered |
| zoo:textView | end | 300-character draft | swapped  | `'Hi We should move the launch to Thursda … ild is not ready and the team needs two'` | d1: swapped in 571 ms, 300 Deletes | final text 688 ms after the swap began | syncs 5 answered (median 19 ms, max 135 ms), 0 unanswered |
| zoo:textView | end | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1387 ms, 999 Deletes | final text 1497 ms after the swap began | syncs 5 answered (median 16 ms, max 312 ms), 0 unanswered |
| zooweb:controlled | end | 300-character draft | kept  | `'Hi we should move the launch to thursda … s not ready and the team needs two more'` | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 10 ms, max 10 ms), 0 unanswered |
| zooweb:controlled | end | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1572 ms, 999 Deletes | final text 1693 ms after the swap began | syncs 5 answered (median 15 ms, max 483 ms), 0 unanswered |
| zooweb:controlled | middle | 300-character draft | FAIL leftover fragments | `'Hi we should move the launch to thursda … should move the launch to thursdaythere'` | d1: swapped in 562 ms, 301 Deletes | final text 538 ms after the swap began | syncs 5 answered (median 14 ms, max 154 ms), 0 unanswered |
| zooweb:controlled | middle | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: swapped in 1550 ms, 1000 Deletes | final text 1686 ms after the swap began | syncs 5 answered (median 9 ms, max 489 ms), 0 unanswered |
| zooweb:textarea | end | 300-character draft | FAIL leftover fragments | `'Hi we should move the launch to thursda … ays we should move the launch to thursd'` | d1: swapped in 554 ms, 300 Deletes, restored 'Hi ' | final text 527 ms after the swap began | syncs 5 answered (median 13 ms, max 146 ms), 0 unanswered |
| zooweb:textarea | end | 1000-character draft | kept  | `'Hi we should move the launch to thursda …  is not ready and the team needs two mor` | d1: rule 3: host changed the draft; d1: kept: not replaceable |  | syncs 2 answered (median 9 ms, max 9 ms), 0 unanswered |
| zooweb:textarea | middle | 300-character draft | FAIL leftover fragments | `'Hi Hi We should move the launch to Thur …  not ready and the team needs two there'` | d1: swapped in 554 ms, 301 Deletes, restored 'Hi ' | final text 749 ms after the swap began | syncs 5 answered (median 14 ms, max 141 ms), 0 unanswered |
| zooweb:textarea | middle | 1000-character draft | swapped  | `'Hi We should move the launch to Thursda … d is not ready and the team needs two mo` | d1: rule 5: result differs in 1537 ms, 1000 Deletes | final text 1616 ms after the swap began | syncs 5 answered (median 11 ms, max 473 ms), 0 unanswered |

## Which to ship

P, not H, and not as prototyped: P needs three changes before it is safe in
WebKit fields. The rows that decide it:

- H breaks the order of text in script-controlled web fields. `unmarkText`
  ends the composition, the page's `input` handler sets the value, and the
  caret lands before the draft (round 1's F saw the same). Rule 4 then keeps
  the draft, correctly, but everything typed after it goes in front of it:
  zooweb:controlled `'Hi  Noted and againso this is what i said'`,
  `'Hikso this is what i said '` after a letter key; zooweb:uppercase
  `' NOTED AND AGAINSO THIS IS WHAT I SAID'`. H had 5 and 6 FAILs out of 14
  there; P never marks, so the page never moves the caret, and P kept the
  draft in those fields (zooweb:uppercase: 24 kept, 2 FAIL, both from build
  1's empty-copy bug).
- H also loses a second draft: a sync while another draft is still marked
  ends that composition, and native fields drop the marked text (round 1's
  E). Every native field lost `and again` in "two back to back" (`'Hi so
  this is what I wrote.'`). H must unmark every held draft before any sync.
- In native fields H, on build 3, swapped 7 (swiftUITextEditor 8) and kept
  6 (5) of 14 runs in each field except refusing; the one FAIL is the second
  draft above. It kept the transcript when
  the user or the host had changed the field (letter, caret moved, cleared,
  appended, tap). P on build 3 in zoo:textView, from the end and the middle, swapped 13
  and kept 14 of 27 with no FAIL; P's long drafts on build 3 swapped in
  every native run.

P's web rows mostly ran on build 1, so their FAIL counts (9 to 11 of 27 in
the plain, controlled and contenteditable fields) mix three causes: build 1's
nudge giving up on an empty copy ("rule 5: no sync" after the Deletes, and
"rule 1: no sync" followed by the written text beside an untouched draft),
the nudge drifting in WebKit ("rule 5: text after changed"), and the short
context match below. Only the last two are WebKit's.

What P needs before it ships, from its FAIL rows:

1. A sync that cannot move the caret. In WebKit the nudge did not come back
   over a trailing space left by Deletes (`'Hi so this is what '`, pushed
   before `'Hi so this is what'` after `' '`), and at the start of the text
   with a stale copy it moved the caret one character right. Check that the
   second push puts the cursor where the first move started, and move back
   if not.
2. On a mismatch in the middle of the Deletes, put the deleted part of the
   draft back before stopping. Stopping as rule 6 says left fragments
   (`'Hi வணக்கம் நண்'`, `'Hi so this is what '`).
3. Trust a pushed context only when it is longer than the text the swap will
   delete. After 300 Deletes WebKit's pushed context matched a short prefix
   of what the keyboard knew; the swap "restored" `Hi ` and the field ended
   wrong (zooweb:textarea `300-character draft`).

The empty field is fine with build 3's nudge: both moves do nothing and the
host still pushes twice (H: `'so this is what I wrote.'`, swapped).

## Today's swap (S) in this run

S ran from the end and into an empty field in zoo:textView, zooweb:controlled
and safari:uppercase. Every run showed the dictation twice, the native
zoo:textView included (`'Hi so this is what i said so this is what I
wrote.'`), where round 1's G passed in every native field. The cause was not
found tonight. These S rows are not a fair control; round 1's G table stays
the control for today's swap.

## Long drafts: time and what the user sees

Build 3, P, from the swap's start to the final text in the field: 300
characters 643 ms (zoo:textField, end) and 716 ms (middle); 1000 characters
1577 ms and 1542 ms; zoo:textView 300 characters 697 and 667 ms, 1000
characters 1558 and 1459 ms; zooweb:controlled 1000 characters 1693 ms; safari:textarea
1000 characters 1471 ms. H in zoo:textField: 300 characters 786 ms, 1000
characters 1670 ms. Each batch of Deletes is one run-loop turn; the slowest
sync after a batch of 999 Deletes took 264 to 483 ms.

Screen recording of P in zoo:textView (build 3, 1000 characters, swapped in
1387 ms, final text 1497 ms after the swap began), frames 0.2 s apart: no
frame shows a shortened or empty field. The text goes from the lowercase
draft to the written text between two neighbouring frames (frames in
`.amp/in` only, not committed).

## Private state: native field against web field

`probe.py dump` in zoo:textView, zooweb:textarea and safari:textarea, with
`Hi |` and nothing marked. The proxy's ivars, the `_UIInputViewControllerState`
and its `TIDocumentState` are the same in all three, apart from addresses and
the document UUID. The only difference is in the text traits the host sends:
the UITextView reports `autocorrectionType = Default; keyboardAppearance =
Light`, both web fields `autocorrectionType = Yes; keyboardAppearance =
Default`. Both traits are public on the proxy, and a page or an app can set
either, so they hint at WebKit but do not prove it. zooweb and Safari match
each other exactly.

## Secure field

The VoiceiQ keyboard never appeared in zoo:secure (the probe never attached
within 30 s): iOS shows its own keyboard in a secure field.

## Not measured

- System apps: Messages compose and search, Reminders, Contacts notes,
  Calendar notes, and Settings or Spotlight search. The night went to Part 1,
  P and H in the zoo and page fields, and to three prototype bugs found on the
  way. The suite can drive them (`app:<bundle>:<label>...` hosts; a reset
  relaunches the app), but nothing was run.
- The React Native input (Expo Go): not run tonight.
- Quill: not tried again.
- The keyboard dismissed while the draft is in the field: the probe stops
  taking commands after `dismissKeyboard()` (see Part 2), so no verdict.
- H and S from the middle of the text (`Hi |there`): not run; H and S ran
  from the end and into an empty field only. S ran in three hosts only.
- P in zoo:search (lost to the dismiss scenario in the first pass), and P
  on build 3 outside zoo:textView and the long-draft reruns.
- Every latency on the zoo rows of Part 1a (the first build logged times
  relative to the command, not to the sync); the zoo rows of the tap trial
  and every web row have real latencies.
- The contenteditable rows of Part 1b (the edits and the readings lag by one
  edit).
