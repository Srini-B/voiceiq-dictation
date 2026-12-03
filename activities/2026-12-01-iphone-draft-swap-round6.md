# 2026-12-01: Draft swap round 6: seeing a refused insert without a nudge

## Why

Round 5 found that in a field that refuses the swap's insert, a nudge
damages the field, so the keyboard must know about the refusal before it
nudges. This round asks whether the refusal shows without any call, and
whether `setMarkedText("")`, then `unmarkText`, then the nudge ends clean.
Measurement only: raw probe ops and a Debug Simulator build.

## Setup

Same as round 5. New: `scripts/draft-probe/round6.py`, groups REFUSAL and
RECOVER, run with `DRAFT_PROBE_RESET_SYNC=none
DRAFT_PROBE_PATHS=markedText,documentContextBeforeInput probe.py suite <host> <group>`.
The private readings are key paths on the live proxy object.

## 1. Is a refusal visible without a nudge?

`setMarkedText("abc")` alone in a turn, 500 ms, `insertText("XYZ")` alone
in a turn, then no call for 400 ms.

| Host | Start | Field at 400 ms | Pushes within 400 ms | Private `markedText` / `documentContextBeforeInput` at 400 ms |
| --- | --- | --- | --- | --- |
| zoo:refusing | end | `'Hi '` sel=[3, 0], nothing marked | `3ms before='Hi ' marked='abc' after=None` | `'abc'` / `'Hi '` |
| zoo:refusing | middle | `'Hi therethere'` sel=[3, 0] marked=[3, 5] | `4ms before='Hi ' marked='abc' after='there'` | `'abc'` / `'Hi '` |
| zoo:limited | end | `'Hi XYZ'` sel=[6, 0] (accepted: 6 ≤ 12) | no push | `nil` / `'Hi XYZ'` |
| zoo:limited | middle | `'Hi therethere'` sel=[3, 0] marked=[3, 5] | `6ms before='Hi ' marked='abc' after='there'` | `'abc'` / `'Hi '` |
| zoo:textView | end / middle | `'Hi XYZ'` / `'Hi XYZthere'` sel=[6, 0] | no push | `nil` / `'Hi XYZ'` |
| zoo:textField | end / middle | `'Hi XYZ'` / `'Hi XYZthere'` sel=[6, 0] | no push | `nil` / `'Hi XYZ'` |
| zoo:controlled | end / middle | `'Hi XYZ'` / `'Hi XYZthere'` sel=[6, 0] | no push | `nil` / `'Hi XYZ'` |
| safari:textarea | end / middle | `'Hi XYZ'` / `'Hi XYZthere'` sel=[6, 0] | no push | `nil` / `'Hi XYZ'` |
| safari:controlled | end / middle | `'Hi XYZabc'` / `'Hi XYZabcthere'` sel=[6, 0], composing | no push | `nil` / `'Hi XYZ'` |
| zooweb:uppercase | end / middle | `'HI XYZABC'` / `'HI XYZABCTHERE'` sel=[6, 0], composing | no push | `nil` / `'Hi XYZ'` |
| Messages compose | end / middle | AX value `'Hi XYZ'` / `'Hi XYZthere'` | no push | `nil` / `'Hi XYZ'` |

Yes. In every refused row (3 of 3), the host pushed back within 3 to 6 ms
on its own, with `marked='abc'` and the text before the cursor unchanged,
and the private `markedText` was still `'abc'` at 400 ms. In no accepted
row (17, including the script-rewritten fields and Messages) was there a
push, and `markedText` was `nil`. In zoo:refusing from the end the field
holds nothing marked, yet the push and the proxy still say `'abc'` is
marked.

## 2. A recovery that ends clean

After the refused insert: `setMarkedText("")` alone in a turn, 300 ms,
`unmarkText` alone in a turn, 300 ms, then the nudge.

| Host | Start | After the insert | After `setMarkedText("")` | After `unmarkText` | After the nudge | Nudge's pushes |
| --- | --- | --- | --- | --- | --- | --- |
| zoo:refusing | end | `'Hi '` sel=[3, 0], nothing marked | `'Hi '` sel=[3, 0] | `'Hi '` sel=[3, 0] | `'Hi '` sel=[3, 0], nothing marked | `11ms 'Hi'\|' '`, `316ms 'Hi '\|''` |
| zoo:refusing | middle | `'Hi therethere'` marked=[3, 5] | `'Hi there'` sel=[3, 0], nothing marked | `'Hi there'` sel=[3, 0] | `'Hi there'` sel=[3, 0] | `10ms 'Hi'\|' there'`, `326ms 'Hi '\|'there'` |
| zoo:limited | end | `'Hi XYZ'` (accepted) | `'Hi XYZ'` sel=[6, 0] | `'Hi XYZ'` | `'Hi XYZ'` sel=[6, 0] | `15ms 'Hi XY'\|'Z'`, `319ms 'Hi XYZ'\|''` |
| zoo:limited | middle | `'Hi therethere'` marked=[3, 5] | `'Hi there'` sel=[3, 0] | `'Hi there'` sel=[3, 0] | `'Hi there'` sel=[3, 0] | `13ms 'Hi'\|' there'`, `320ms 'Hi '\|'there'` |

Clean in all four rows: the field ends exactly as before the dictation,
the nudge does no damage, and its last push is true. From the end the
caret stayed at 3 throughout; round 5's `sel=[2, 0]` after
`setMarkedText("")` did not recur (round 5 ran it after a damaging nudge,
this round straight after the insert).

## Not measured

Nothing from the list.
