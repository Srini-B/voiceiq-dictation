# 2026-12-01: Draft swap round 5: kept drafts, refusing fields, the reformatting split

## Why

The design is heading to today's swap in every prose field, a nudge that
reads the last push, and a repair when the push shows the draft still after
the caret. Three earlier cases could still break that; this round measures
each. Measurement only: raw probe ops and Debug Simulator builds; the
shipped swap is unchanged.

## Setup

Same device kind, probe, zoo and page as rounds 1 to 4. New:
`scripts/draft-probe/round5.py`, groups KEPT, REFUSE, SYSNUDGE, run with
`DRAFT_PROBE_RESET_SYNC=none probe.py suite <host> <group>`, and the zoo
field `limited` (a `UITextField` that refuses any change making its text
longer than 12 UTF-16 units). Nudge as in round 4: -1, 300 ms, +1, 300 ms,
each alone in a turn. Pushes: `ms 'before'|'after' (length of before)`.

## 1. A draft kept as heard

`setMarkedText("abc")`, 500 ms, `unmarkText` alone in a turn, 300 ms,
nudge; then, in the rewritten fields, `adjustTextPosition(3)`.

| Host | Start | Field after unmark and nudge | Last push of the nudge | After adjust 3 | Its push |
| --- | --- | --- | --- | --- | --- |
| safari:controlled | end | `'Hi abc'` sel=[3, 0] | `'Hi '\|'abc'` | sel=[6, 0] | `'Hi abc'\|''` |
| safari:controlled | middle | `'Hi abcthere'` sel=[3, 0] | `'Hi '\|'abcthere'` | sel=[6, 0] | `'Hi abc'\|'there'` |
| zooweb:controlled | end | `'Hi abc'` sel=[3, 0] | `'Hi '\|'abc'` | sel=[6, 0] | `'Hi abc'\|''` |
| zooweb:controlled | middle | `'Hi abcabc'` sel=[6, 0] (the reset to `Hi there` did not take; the field kept the end run's text) | `'Hi abc'\|'abc'` | sel=[9, 0] | `'Hi abcabc'\|''` |
| safari:uppercase | end | `'HI ABC'` sel=[3, 0] | `'HI '\|'ABC'` | sel=[6, 0] | `'HI ABC'\|''` |
| safari:uppercase | middle | `'HI ABCTHERE'` sel=[3, 0] | `'HI '\|'ABCTHERE'` | sel=[6, 0] | `'HI ABC'\|'THERE'` |
| safari:textarea | end / middle | `'Hi abc'` / `'Hi abcthere'` sel=[6, 0] | `'Hi abc'\|''` / `\|'there'` | no move (control) | |
| zoo:textView | end / middle | `'Hi abc'` / `'Hi abcthere'` sel=[6, 0] | `'Hi abc'\|''` / `\|'there'` | no move (control) | |

Confirmed: in a rewritten field `unmarkText` leaves the caret before the
draft, and the nudge's last push shows it (`'Hi '|'abc'`), the same signal
as the stray draft after a swap. A move of 3 puts the caret right after
`abc`. The first push after `unmarkText` in Safari still reads
`'Hi abc'|''` (stale; uppercase fields even push lower case).

## 2. A field that refuses the write

`setMarkedText("abc")`, 500 ms, `insertText("XYZ")`, 300 ms, nudge.

| Host | Start | Field after the swap | After the nudge | Pushes |
| --- | --- | --- | --- | --- |
| zoo:refusing | end | `'Hi '` sel=[3, 0], nothing marked | `'HiHi '` sel=[4, 0] marked=[2, 2] | `'Hi'\|' '`, `'Hi'\|' '` |
| zoo:refusing | middle | `'Hi therethere'` sel=[3, 0] marked=[3, 5] | unchanged | `'Hi '\|'there'`, `'Hi '\|'there'` |
| zoo:limited | end | `'Hi XYZ'` sel=[6, 0] (accepted: 6 ≤ 12) | unchanged | `'Hi XY'\|'Z'`, `'Hi XYZ'\|''` |
| zoo:limited | middle | `'Hi therethere'` sel=[3, 0] marked=[3, 5] | unchanged | `'Hi '\|'there'`, `'Hi '\|'there'` |

Each refused case shows on every run (three runs per row, same values).
The pushes never show the duplicated `there`: they read `'Hi '|'there'`
while the field holds `'Hi therethere'`. At the end, the nudge itself
duplicated `Hi`: the -1 re-marked the word before the caret.

What restores the field, each from a fresh run:

| Host | Start | `unmarkText` alone | then nudge | `setMarkedText("")` alone | then nudge |
| --- | --- | --- | --- | --- | --- |
| zoo:refusing | end (field `'HiHi '` after the nudge) | `'HiHi '` sel=[4, 0], nothing marked | `'HiHi '`, push `'HiHi'\|' '` | `'Hi '` sel=[2, 0] (text restored, caret one back) | `'HHii '` marked=[1, 2] |
| zoo:refusing | middle | `'Hi therethere'` sel=[3, 0], nothing marked (doubled text becomes plain) | push `'Hi '\|'therethere'` | `'Hi there'` sel=[3, 0], nothing marked: exact | `'HiHi there'` sel=[4, 0] marked=[2, 2] |
| zoo:limited | end (field `'Hi XYZ'`) | `'Hi XYZ'` (nothing to fix) | `'Hi XYZ'\|''` | `'Hi XYZ'` | `'Hi XYXYZZ'` marked=[5, 3] |
| zoo:limited | middle | `'Hi therethere'`, nothing marked | push `'Hi '\|'therethere'` | `'Hi there'` sel=[3, 0]: exact | `'HiHi there'` marked=[2, 2] |

So `setMarkedText("")` alone in a turn restores the field exactly in the
middle case; `unmarkText` makes the doubling permanent. After
`setMarkedText("")`, the nudge damages the field in every row (it re-marks
the word before the caret), and only then does the push show the real text.

## 3. zoo:reformatting, "dictation, Noted, dictation", from the middle

Five runs through the keyboard's real draft code, with the round 3 probe
fix: 0 of 5 exact. All five ended
`'Hi so this is what I wrote. Notedt and again. here'`.

The zoo log of run 1 names the step:

```
173.20 "Hi so this is what i said there"     marked=[3, 23]  sel=[26, 0]
175.14 "Hi so this is what I wrote. there"   marked=None     sel=[28, 0]
176.94 "Hi so this is what I wrote. Notedthere"  sel=[34, 0]
177.94 "Hi so this is what I wrote. Notedt and again here"  marked=[34, 11]
179.96 "Hi so this is what I wrote. Notedt and again. here" sel=[46, 0]
```

The typed ` Noted` went in at 28, after the written text's trailing space,
making `wrote.  Noted` (two spaces). The field's `textViewDidChange`
replaces `"  "` with `" "` and puts the caret back at its old location
(34), which is now one past `Noted`, inside `there`. The second dictation
goes in there. The cause is this test field's own reformatter, which moves
the caret without adjusting for the text it removed, not the keyboard.

## 4. Messages compose (system app)

Host `app:com.apple.MobileSMS:+1 (888) 555-1212:Message` (a conversation's
message field), `Hi ` typed through the probe, then `insertText("abc")`,
600 ms, nudge.

| Accessibility value before | After | Pushes |
| --- | --- | --- |
| `'Hi abc'` | `'Hi abc'` | `6ms 'Hi ab'\|'c'`, `320ms 'Hi abc'\|''` |

The nudge was harmless and its last push was true. One push per move, as in
the native zoo fields.

## Not measured

Nothing from the list. Anomaly: one zooweb:controlled middle reset did not
take (section 1).
