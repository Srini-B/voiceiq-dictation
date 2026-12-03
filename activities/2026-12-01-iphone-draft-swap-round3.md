# 2026-12-01: Draft swap round 3: why S doubled, and a one-space canary

## Why

Round 2 (`2026-12-01-iphone-draft-swap-prototypes.md`) saw today's swap (S)
double in fields where round 1 found it exact. That decides whether S can
stay the swap. This round also asks whether a one-space marked "canary"
(`setMarkedText(" ")`, then `setMarkedText("")`, each alone in a turn) can
tell a field that breaks marked text before any draft goes in. Measurement
only: Debug Simulator builds, the shipped swap is unchanged.

## Setup

Same device kind, probe, zoo and page as rounds 1 and 2 (iOS 27.0
Simulator, new device with no Apple ID, deleted afterwards). New:
`scripts/draft-probe/round3.py` (groups CANARY, WAIT, COPY, CONTEXT, run
with `probe.py suite <host> <groups>`), the probe op `sync` with
`text: "wait"` (send -1, wait for its push, send +1 only if that push shows
the caret one character back), and S rows that quote the keyboard's own log
(`bridge.keyboardLog` in the app group's defaults). Those quoted lines lag:
the defaults file is read from disk, so a row often shows the previous
scenario's lines too.

Switches: `DRAFT_PROBE_RESET_SYNC=none` skips the nudge each run starts
with; `DRAFT_PROBE_CANARY_NUDGE=0` skips the nudge between canary and swap;
`DRAFT_PROBE_CANARY_END=unmark` sends `unmarkText` alone in a third turn
after the canary.

## 1. Why S doubled in round 2

Cause: a probe bug, not the keyboard. `DraftProbe.poll()` reset its
name-to-UUID table (`ids = [:]`) at the start of every command. `swap.py`
sends the draft and its written text in separate commands, so the written
text named a new UUID, the keyboard found no draft to replace, and typed the
written text beside it. Fixed: `ids` now resets only on `pReset`.

S after the fix, from the end (`Hi |`), 15 scenarios each:

| Host | Reset nudge | Doubled | Result |
| --- | --- | --- | --- |
| zoo:textView | on | 0 | every swap scenario `swapped`; kept where the user or host edited around the draft (as designed) |
| zoo:textView | off | 0 | same as with the nudge, e.g. `'Hi so this is what I wrote.'` |
| safari:textarea | on | 0 | `'Hi so this is what I wrote.'`, `'Hi so this is what I wrote. Noted and again.'`, Tamil `'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?'` |
| safari:textarea | off | 0 | every row "spacing only": `'Hi  So this is what I wrote.'` (two spaces, capital S); the empty field gave `'so this is what I wrote.'` (lower case) |

So the first nudge does not cause doubling. Without it the keyboard's copy
still holds the previous scenario's text after a page-side reset, and the
real draft code takes its spacing and capitals from that stale copy.

Keyboard log lines for these runs (no run doubled, so these are from
passing and kept runs): `draft typed in com.apple.mobilesafari, session
DFD5, with text`, `written text replaced its draft in
com.apple.mobilesafari, session DFD5, with text`, `draft stays as heard: the
user edited the field`, `written text not typed: its draft went in where
this keyboard no longer is, and stays as heard`. Lines from a doubled run
are in section 2 (zooweb:uppercase).

## 2. The one-space canary

Each row: reset the field, canary, then today's swap through the keyboard's
real draft code (draft `so this is what i said`, written text one second
later), with no reset in between. "Exact" means text, caret and "nothing
marked" all equal the field before the canary.

### Canary, then S directly (no nudge)

| Host | Start | Canary left the field | S |
| --- | --- | --- | --- |
| zoo:textView | end / middle | exact / exact | pass `'Hi so this is what I wrote.'` / pass `'Hi so this is what I wrote. there'` |
| zoo:textField | end / middle | exact / exact | pass / pass |
| zoo:controlled | end / middle | exact / exact | pass / pass |
| zooweb:textarea | end / middle | exact / exact | pass / pass |
| zooweb:input | end / middle | exact / exact | spacing only `'Hi so this is what I wrote. '` (reset left the caret at 2) / pass |
| zooweb:contenteditable | end / middle | exact / exact | pass / pass |
| zooweb:controlled | end | `'Hi  '` sel=[3, 0], nothing marked | doubled `'Hi so this is what I wrote.so this is what i said '` |
| zooweb:controlled | middle | `'Hi  there'` sel=[3, 0] | doubled `'Hi so this is what I wrote. so this is what i said  there'` |
| zooweb:uppercase | end | `'HI  '` sel=[2, 0] | doubled `'HI SO THIS IS WHAT I WROTE. SO THIS IS WHAT I SAID  '` |
| zooweb:uppercase | middle | `'HI  THERE'` sel=[3, 0], composing | doubled `'HI SO THIS IS WHAT I WROTE. SO THIS IS WHAT I SAID  THERE'` |
| safari:textarea | end / middle | exact / exact | pass / pass |
| safari:controlled | end | `'Hi  '` sel=[3, 0] | doubled `'Hi so this is what I wrote.so this is what i said '` |
| safari:controlled | middle | `'Hi  there'` sel=[3, 0] | doubled `'Hi so this is what I wrote. so this is what i said  there'` |

The ground truth predicts S in all 20 rows: exact → S passes, a leftover
space → S doubles. `setMarkedText("")` never removes the leftover space in a
script-rewritten field; those fields hold no marked text, so there is
nothing left to clear.

### But the keyboard cannot see the canary's result

The probe sampled the proxy right after the canary:

| Host | Start | Field after canary | `documentContextBeforeInput` / `AfterInput` |
| --- | --- | --- | --- |
| zooweb:textarea | end | `'Hi '` (exact) | `'Hi '` / `None` |
| zooweb:controlled | end | `'Hi  '` sel=3 | `'Hi '` / `None` |
| safari:textarea | middle | `'Hi there'` (exact) | `'Hi '` / `'there'` |
| safari:controlled | middle | `'Hi  there'` sel=3 | `'Hi '` / `'there'` |

The pushed state after a nudge also reads the same for both:

| Host | Start | Field | Nudge pushed |
| --- | --- | --- | --- |
| zooweb:textarea (with `unmarkText` after the canary) | end | `'Hi '` | `'Hi '\|''` (equals) |
| zooweb:controlled (with `unmarkText`) | end | `'Hi  '` sel=3 | `'Hi '\|''` (differs: misses the space after the caret) |
| zooweb:controlled (with `unmarkText`) | middle | `'Hi  there'` sel=3 | `'Hi '\|'there'` (differs) |
| safari:controlled (no `unmarkText`) | end | `'Hi  '` sel=3 | `'Hi '\|''` (differs) |

No `textDidChange` or `selectionDidChange` reached the keyboard during the
canary in any host. So the canary does sort fields correctly, but by the
ground truth only: no reading the keyboard has, copy or pushed state,
differs between "left exactly as it was" and "left a space behind". As a
keyboard-side test it does not work, and it damages a breaking field (the
stray space stays).

### The nudge after `setMarkedText("")` damages fields

With a nudge between canary and swap (the order first asked for), the
-1/+1 re-marked the word before the caret and duplicated it:

| Host | Start | Field after canary + nudge | Pushed | S afterwards |
| --- | --- | --- | --- | --- |
| zoo:textView | end | `'HiHi '` sel=[4, 0] marked=[2, 2] | `'Hi'\|' '` | pass `'Hi so this is what I wrote. '` (the draft replaced the marked `Hi`) |
| zoo:textField, zoo:controlled | end / middle | `'HiHi '`, `'HiHi there'` marked=[2, 2] | `'Hi'\|' '` | pass (spacing only) |
| zooweb:textarea | middle | `'Hithere there'` composing | `'Hi '\|'there'` | `'Hiso this is what I wrote.  there'` |
| zooweb:input | end | `'HHii '` composing | `'Hi'\|' '` | other `'Hso this is what I wrote.i '` |
| zooweb:contenteditable | end | `'HHii'` composing | `'Hi'\|''` | other `'Hso this is what I wrote.i'` |
| safari:textarea | end | `'Hi '` (unchanged) | `'Hi '\|''` | pass |
| safari:textarea | middle | `'Hithere there'` composing | `'Hi '\|'there'` | `'Hiso this is what I wrote.  there'` |

`unmarkText` alone in a turn after the canary prevents this: with it, the
nudge was truthful and harmless in zoo:textView, zooweb:textarea,
zooweb:input and safari:textarea, from both starts, and S passed in all
eight rows.

## 3. The waiting nudge and the stranded caret (zoo:textView, safari:textarea)

`sync wait`: send -1, take the first push, send +1 only if that push shows
the caret one character back. Raw moves: -1, +1, a second +1, each alone in
a turn 400 ms apart. Copy = `documentContextBeforeInput|AfterInput`.

| Host | Case | Pushes, in order (before\|after) | Outcome |
| --- | --- | --- | --- |
| zoo:textView | caret moved to the start by the host, copy stale | wait: first push `''\|'Hi abc'` | not one back, no +1; field `'Hi abc'` sel=[0, 0] before and after (caret stayed) |
| zoo:textView | after Deletes (`insert "so this is what i said"`, delete 6) | -1 `'Hi so this is what'\|' '`; +1 `'Hi so this is what '\|''`; 2nd +1 `'Hi so this is what '\|''` | one push per move, each correct; no strand |
| zoo:textView | typed with a trailing space / set by the host | same three pushes | no strand |
| zoo:textView | after Deletes, no trailing space | -1 `'Hi so this is what '\|'i'`; +1 `'Hi so this is what i'\|''` | no strand |
| zoo:textView | wait nudge after Deletes | first push `'Hi so this is what'\|' '` (moved=True), then +1 → `'Hi so this is what '\|''` | truthful, caret back at the end |
| safari:textarea | caret to start | `caretStart` did not move Safari's caret (field sel=[6, 0]); wait: first push `'Hi abc'\|''`, not one back, no +1 | field afterwards sel=[5, 0]: the -1 went in and stayed, caret stranded one back |
| safari:textarea | every raw case | two pushes per move, about 10 ms apart: the first restates the old position, the second the new one, e.g. after -1 `'Hi so this is what '\|''` (14 ms) then `'Hi so this is what'\|' '` (24 ms) | after the +1 both pushes read `'Hi so this is what '\|''` |
| safari:textarea | wait nudge after Deletes | first push `'Hi so this is what '\|''` (moved=False), no +1 | field `'Hi so this is what '` sel=[18, 0]: caret stranded one back |

So in Safari the waiting nudge strands the caret by its own logic: the first
push after -1 is the old state. Round 2's stranded push
`'Hi so this is what'|' '` is exactly Safari's second push after -1 with no
+1 behind it. A second +1 changes nothing once the caret is back. In
zoo:textView (native) no case stranded. With the text typed by `insertText`,
set by the host, with or without a trailing space: no difference in either
host. In safari:textarea's "after Deletes" and "typed" rows the page reset
before them did not take (the field still held `'Hi abc'` text), so those
rows ran on a longer text; the push pattern is the same.

The "field" caret column read at sample time lagged one step in zoo:textView
(e.g. `sel=[18, 0]` before the -1 on a 19-character text), so caret
positions above come from the pushes and the copy, not that column.

## 4. Does the keyboard's copy track the host through Deletes

After `insertText(text)` and one waiting nudge, one `deleteBackward` per
step, 150 ms apart, no sync; after each, `documentContextBeforeInput`
against the field's text before the cursor. "Agreed" allows the copy to be
a suffix of the field once it is 32 characters or longer (hosts push a
window).

| Host | Text | Deletes | First disagreement | Copy runs empty |
| --- | --- | --- | --- | --- |
| zoo:textView | `வணக்கம் 👋` after `Hi ` | 13 | none | never |
| zoo:textView | family emoji after `Hi ` | 11 | none | from Delete 7, field then empty too |
| zoo:textView | 300 characters after `Hi ` | 304 | Delete 269: the copy is a 300-character window, so with 31 left it is shorter than the field's 34 (same last characters) | from Delete 300, field still holds 3 (`Hi `) |
| safari:textarea | `வணக்கம் 👋` | 13 | none | from Delete 11, field then empty |
| safari:textarea | family emoji | 11 | none | from Delete 2, field then empty |
| safari:textarea | 300 characters | 304 | Delete 69, same window effect | from Delete 100, field still holds 199 characters before the cursor |

The copy never disagreed with the field except by holding a shorter window:
300 characters in zoo:textView, 100 in safari:textarea after the waiting
nudge. Not measured: zooweb fields, safari:controlled, contenteditable.

## 5. How much context a host pushes

1000 characters before the cursor and 200 after:

| Host | Copy before sync | Pushes | Copy after sync |
| --- | --- | --- | --- |
| zoo:textView | 300 / 200 | 300 / 201, then 300 / 200 | 300 / 200 |
| safari:textarea | not measured: the page reset to 1200 characters did not take (field stayed `'Hi '`) | `3 / 0`, then `2 / 1` (the waiting nudge stranded the caret one back, as in section 3) | 2 / 1 |

### Replay: safari:textarea, P, "300-character draft", from the end

Every push of the run (ms after its command began, before/after lengths,
last characters before the cursor):

```
869 0/0 ''          (keyboard attached)
16 3/0 'Hi '   24 3/0 'Hi '   32 3/0 'Hi '   41 3/0 'Hi '   sync reset → 'Hi '
15 3/0 'Hi '   25 3/0 'Hi '   35 3/0 'Hi '                 sync base → 'Hi '
99 3/0 'Hi '   107 3/0 'Hi '  112 3/0 'Hi '                sync typed → 'Hi ' (stale: the draft had gone in)
stop: rule 3: host changed the draft (0 Deletes)
178 100/0 '…is not ready and the team needs two more'
stop: kept: not replaceable (0 Deletes)
```

Result: kept, the raw draft stays, nothing lost. Round 2's run of the same
scenario ended "restored 'Hi '"; this run did not. Two causes show in the
pushes: Safari answered the "typed" sync with the state from before the
insert, and its push holds only 100 characters before the cursor, so a
300-character draft can never be checked against it.

## Not measured

- Messages compose (item 5): not run, out of time.
- COPY and CONTEXT in zooweb fields, safari:controlled and contenteditable.
- WAIT in zooweb:textarea, zooweb:input, safari:controlled and a
  contenteditable (only zoo:textView and safari:textarea ran).
- A doubled S run with the keyboard's own log lines: no S run doubled after
  the probe fix; the doubled rows in section 2 come from the canary's
  leftover space, and their quoted log lines were empty or lagged.

## Differed between runs

- safari:textarea P "300-character draft": round 2 restored `'Hi '`, this
  round kept the draft.
- zooweb:input and zooweb:uppercase resets sometimes left the caret at 2 in
  `'Hi '` (rows say so).
- safari:textarea page resets did not take twice (section 3, section 5).
