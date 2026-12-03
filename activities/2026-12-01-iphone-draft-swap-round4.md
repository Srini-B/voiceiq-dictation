# 2026-12-01: Draft swap round 4: seeing and removing the stray draft

## Why

Round 3 showed today's swap (S) is exact except in fields whose script
rewrites the value, and that nothing tells the keyboard beforehand. This
round asks whether the keyboard can see the damage right after the swap,
and take the stray draft back out. Measurement only, raw probe ops, Debug
Simulator build; the shipped swap is unchanged.

## Setup

Same device kind, probe, zoo and page as rounds 1 to 3. New:
`scripts/draft-probe/round4.py`, group R4, run with
`DRAFT_PROBE_RESET_SYNC=none [DRAFT_PROBE_STARTS=end|middle] [DRAFT_PROBE_LONG=1] probe.py suite <host> R4`.
Each case resets the field, nudges, then runs the step. Nudge: `adjust -1`
alone in a turn, 300 ms, `adjust +1` alone in a turn, 300 ms; 300 ms
outlasts Safari's second push (8 to 25 ms after its first). Pushes are
listed as `ms 'before'|'after' (length of before)`.

The page's `composing` flag stayed true in every rewritten field
(`marked=composing` below): the page saw `compositionstart` and no
`compositionend`. That is page-side only; no reading in the keyboard shows it.

## 1. Is the damage visible after the swap

`setMarkedText("abc")`, 500 ms, `insertText("XYZ")`, 300 ms, nudge.

| Host | Start | Field before and after the nudge | Pushes | Nudge changed the field |
| --- | --- | --- | --- | --- |
| safari:controlled | end | `'Hi XYZabc'` sel=[6, 0] | `11ms 'Hi XYZ'\|''`; `163ms 'Hi XY'\|'Zabc'`; `317ms 'Hi XY'\|'Zabc'`; `322ms 'Hi XYZ'\|'abc'` | no |
| safari:controlled | middle | `'Hi XYZabcthere'` sel=[6, 0] | `… 312ms 'Hi XYZ'\|'abc'` | no |
| zooweb:controlled | end | `'Hi XYZabc'` sel=[6, 0] | `3ms 'Hi XYZ'\|''`; `14ms 'Hi XY'\|'Zabc'`; `320ms 'Hi XY'\|'Zabc'`; `323ms 'Hi XYZ'\|'abc'` | no |
| zooweb:controlled | middle | `'Hi XYZabcthere'` | `… 318ms 'Hi XYZ'\|'abcthere'` | no |
| safari:uppercase | end | `'HI XYZABC'` sel=[6, 0] | `11ms 'Hi XYZ'\|''`; `30ms 'HI XY'\|'ZABC'`; … `324ms 'HI XYZ'\|'ABC'` | no |
| safari:uppercase | middle | `'HI XYZABCTHERE'` | `… 336ms 'HI XYZ'\|'ABCTHERE'` | no |
| safari:textarea | end | `'Hi XYZ'` | `11ms 'Hi XYZ'\|''`; `225ms 'Hi XY'\|'Z'`; `321ms 'Hi XY'\|'Z'`; `326ms 'Hi XYZ'\|''` | no |
| safari:textarea | middle | `'Hi XYZthere'` | `… 323ms 'Hi XYZ'\|'there'` | no |
| zoo:textView | end | `'Hi XYZ'` | `32ms 'Hi XY'\|'Z'`; `324ms 'Hi XYZ'\|''` | no |
| zoo:textView | middle | `'Hi XYZthere'` | `10ms 'Hi XY'\|'Zthere'`; `316ms 'Hi XYZ'\|'there'` | no |

Yes: the nudge's last push shows the stray draft after the caret
(`'Hi XYZ'|'abc'`) in every rewritten field, and `'Hi XYZ'|''` (or
`|'there'`) in the controls. The nudge never damaged a field, so the
`unmarkText` variant was not needed. The first push in Safari is the stale
state from before the move, and in safari:uppercase even shows `'Hi XYZ'`
in lower case; only the last push is the truth.

## 2. Taking the stray draft out

Right after step 1: `adjustTextPosition(3)` alone in a turn, then three
Deletes in one turn, then a last nudge.

| Host | Start | After adjust 3 | After 3 Deletes | Keyboard copy | Last nudge's push |
| --- | --- | --- | --- | --- | --- |
| safari:controlled | end | sel=[9, 0]; pushes `'Hi XYZ'\|'abc'`, `'Hi XYZabc'\|''` | `'Hi XYZ'` sel=[6, 0] | `'Hi XYZ'\|None` | `'Hi XYZ'\|''` |
| safari:controlled | middle | sel=[9, 0]; `'Hi XYZabc'\|'there'` | `'Hi XYZthere'` sel=[6, 0] | `'Hi XYZ'\|'there'` | `'Hi XYZ'\|'there'` |
| zooweb:controlled | end | sel=[9, 0]; `'Hi XYZabc'\|''` | `'Hi XYZ'` sel=[6, 0] | `'Hi XYZ'\|None` | `'Hi XYZ'\|''` |
| zooweb:controlled | middle | sel=[9, 0]; `'Hi XYZabc'\|'there'` | `'Hi XYZthere'` | `'Hi XYZ'\|'there'` | `'Hi XYZ'\|'there'` |
| safari:uppercase | end | sel=[9, 0]; `'HI XYZABC'\|''` | `'HI XYZ'` sel=[6, 0] | `'HI XYZ'\|None` | `'HI XYZ'\|''` |
| safari:uppercase | middle | sel=[9, 0]; `'HI XYZABC'\|'THERE'` | `'HI XYZTHERE'` | `'HI XYZ'\|'THERE'` | `'HI XYZ'\|'THERE'` |

The repair was exact in all six rows. The Deletes brought no push; the
copy was right anyway.

## 3. A key typed during the draft

`setMarkedText("abc")`, 500 ms, `insertText("abc")` and `insertText("k")`
in one turn, 300 ms, nudge; then the step 2 repair.

| Host | Start | Field after the key | Last push of the nudge | After the repair | Last nudge's push |
| --- | --- | --- | --- | --- | --- |
| safari:controlled | end | `'Hi abckabc'` sel=[7, 0] | `'Hi abck'\|'abc'` | `'Hi abck'` sel=[7, 0] | `'Hi abck'\|''` |
| safari:controlled | middle | `'Hi abckabcthere'` | `'Hi abck'\|'abcthere'` | `'Hi abckthere'` | `'Hi abck'\|'there'` |
| zooweb:controlled | end / middle | `'Hi abckabc'` / `'Hi abckabcthere'` | `'Hi abck'\|'abc'` / `\|'abcthere'` | `'Hi abck'` / `'Hi abckthere'` | `'Hi abck'\|''` / `\|'there'` |
| safari:uppercase | end / middle | `'HI ABCKABC'` / `'HI ABCKABCTHERE'` | `'HI ABCK'\|'ABC'` / `\|'ABCTHERE'` | `'HI ABCK'` / `'HI ABCKTHERE'` | `'HI ABCK'\|''` / `\|'THERE'` |
| safari:textarea | end / middle | `'Hi abck'` / `'Hi abckthere'` | `'Hi abck'\|''` / `\|'there'` | no repair (control) | |
| zoo:textView | end / middle | `'Hi abck'` / `'Hi abckthere'` | `'Hi abck'\|''` / `\|'there'` | no repair (control) | |

Expected `Hi abck`: reached in every rewritten row. One row read "CHANGED"
(safari:controlled, end): the page's reading before the nudge was
`'Hi abc'` sel=[3, 0], but the nudge's first push already read `'Hi abck'`,
so that reading lagged; the field was `'Hi abckabc'` before and after.

## 4. Units for the move (safari:controlled, draft `வணக்கம் 👋`)

The draft is 7 grapheme clusters, 9 scalars, 10 UTF-16 units.

| Offset | Caret after the move | Pushes | Deletes that remove exactly the draft |
| --- | --- | --- | --- |
| 7 | sel=[16, 0] (6 + 10 UTF-16), past the draft | `'Hi XYZ'\|'வணக்கம் 👋'`, then `'Hi XYZவணக்கம் 👋'\|''` | 9: Delete 1 took `👋`, 2 the space, 3 to 9 one scalar each (`'Hi XYZவணக்கம்'` → `'Hi XYZவணக்கம'` …); Delete 10 took `Z` |
| 9 | sel=[6, 0], did not move | `'Hi XYZ'\|'வணக்கம் 👋'` twice | none: Deletes ate `XYZ`, `Hi ` and stopped at sel 0 |
| 10 | sel=[6, 0], did not move | same | none, same |

Both starts gave the same rows. So Safari moves by grapheme clusters and
deletes by scalars. A move past the end of the text is ignored silently,
and the push after it shows the caret did not move, so the keyboard can
check before it deletes.

## 5. The 300-character draft (safari:controlled, end)

| Stage | Push lengths (before / after) | Field |
| --- | --- | --- |
| step 1 nudge | 6/0, 5/100, 5/100, 6/100 | `'Hi XYZ' + draft`, caret 6 |
| adjust 300 | 6/100, then 100/0 | caret 306 |
| 300 Deletes | 2/0, 2/0 (`'YZ'\|''`); keyboard copy `'YZ'\|None` | `'Hi XYZ'` (page reading lagged at sel 263) |
| last nudge | 2/0, 5/1, 5/1, 6/0 (`'Hi XYZ'\|''`) | `'Hi XYZ'` |

The repair was exact, but only 100 characters of the stray draft are ever
visible: the after-text after step 1 and the before-text after the move are
100-character windows. The copy after the Deletes was wrong (`'YZ'`, the
100-character window minus 300 Deletes), and the pushes that followed the
Deletes repeated it. Only the last nudge was true again.

## Not measured

- safari:textarea middle failed once with "keyboard did not appear";
  a rerun passed and is in the tables.
