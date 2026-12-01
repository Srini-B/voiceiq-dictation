# 2026-12-01 to 12-02: iPhone drafts in every field (first-tier suite, partial)

Why: the keyboard now shows the transcript as a draft in every prose field and checks every swap (`DraftCheck`). The app list and the Advanced switch are gone. This entry records the Simulator suite (`scripts/draft-probe/everywhere.py`) that judges each case by the field's real text: the zoo's accessibility value, or the page's own `value`.

When: the run began on 2026-12-02 at about 00:45 IST. It was paused at 01:10 IST to give the Mac queue to a release gate. Rows marked "not run yet" resume when the queue turn returns.

## Result so far

In refusing and limited fields, the expected text is the start text. These fields take no insert, so the written text waits in Paste last.

| Host | Case | Expected | Field text | Result | Draft shown | Check | Caret |
|---|---|---|---|---|---|---|---|
| zoo:textView | empty | So this is what I wrote.  | So this is what I wrote. | pass | 1 | clean 131 ms | right |
| zoo:textView | end | Hi there. So this is what I wrote.  | Hi there. So this is what I wrote. | pass | 1 | clean 127 ms | right |
| zoo:textView | middle | Hi So this is what I wrote. there | Hi so this is what I wrote. there | pass | 1 | clean 136 ms | right |
| zoo:textView | twice | Hi So this is what I wrote. And again.  | Hi so this is what I wrote. And again. | pass | 2 | clean 129 ms, clean 127 ms | right |
| zoo:textView | key | Hi so this is what i said  | Hi so this is what i said | pass | 1 | clean 177 ms | right |
| zoo:textView | long | Hi We should move the launch to Thursday.  | Hi we should move the launch to Thursday. | pass | 1 | clean 134 ms | right |
| zoo:textView | emoji | Hi See you there 👋  | Hi See you there 👋 | pass | 1 | clean 121 ms | right |
| zoo:textView | emoji-middle | Hi See you there 👋 there | Hi See you there 👋 there | pass | 1 | clean 121 ms | right |
| zoo:textView | kept |  |  | not run (followed dismiss; keyboard gone) |  |  |  |
| zoo:textView | learned | Hi So this is what I wrote.  | Hi so this is what I wrote. | pass | 1 | clean 117 ms | right |
| zoo:textView | dismiss | Hi so this is what i said  | Hi so this is what i said | text right; left marked | 0 |  | right |
| zoo:textField | empty | So this is what I wrote.  | So this is what I wrote. | pass | 1 | clean 129 ms | right |
| zoo:textField | end | Hi there. So this is what I wrote.  | Hi there. So this is what I wrote. | pass | 1 | clean 113 ms | right |
| zoo:textField | middle | Hi So this is what I wrote. there | Hi so this is what I wrote. there | pass | 1 | clean 124 ms | right |
| zoo:textField | twice | Hi So this is what I wrote. And again.  | Hi so this is what I wrote. And again. | pass | 2 | clean 127 ms, clean 120 ms | right |
| zoo:textField | key | Hi so this is what i said  | Hi so this is what i said | pass | 1 | clean 154 ms | right |
| zoo:textField | long | Hi We should move the launch to Thursday.  | Hi we should move the launch to Thursday. | pass | 1 | clean 130 ms | right |
| zoo:textField | emoji | Hi See you there 👋  | Hi See you there 👋 | pass | 1 | clean 119 ms | right |
| zoo:textField | emoji-middle | Hi See you there 👋 there | Hi See you there 👋 there | pass | 1 | clean 119 ms | right |
| zoo:textField | kept |  |  | not run (followed dismiss; keyboard gone) |  |  |  |
| zoo:textField | learned | Hi So this is what I wrote.  | Hi so this is what I wrote. | pass | 1 | clean 124 ms | right |
| zoo:textField | dismiss | Hi so this is what i said  | Hi so this is what i said | text right; left marked | 0 |  | right |
| zoo:refusing | empty |  |  | pass | 1 | refused 87 ms | right |
| zoo:refusing | end | Hi there.  | Hi there.  | pass | 1 | refused 90 ms | right |
| zoo:refusing | middle | Hi there | Hi there | pass | 1 | refused 90 ms | right |
| zoo:refusing | twice | Hi  | Hi  | pass | 1 | refused 88 ms | right |
| zoo:refusing | key | Hi  | Hi  | pass | 1 | refused 94 ms | right |
| zoo:refusing | long | Hi  | Hi  | pass | 1 | refused 88 ms | right |
| zoo:refusing | emoji | Hi  | Hi  | pass | 1 | refused 89 ms | right |
| zoo:refusing | emoji-middle | Hi there | Hi there | pass | 1 | refused 88 ms | right |
| zoo:refusing | kept | Hi there |  | not run (followed dismiss; keyboard gone) |  |  |  |
| zoo:refusing | learned | Hi  | Hi  | pass | 0 | declined 3 ms | right |
| zoo:refusing | dismiss | Hi  | Hi so this is what i said | text right; left marked | 0 |  | right |
| zoo:limited | empty |  |  | pass | 1 | refused 89 ms | right |
| zoo:limited | end | Hi there.  | Hi there.  | pass | 1 | refused 73 ms | right |
| zoo:limited | middle | Hi there | Hi there | pass | 1 | refused 83 ms | right |
| zoo:limited | twice | Hi  | Hi  | pass | 1 | refused 90 ms | right |
| zoo:limited | key | Hi  | Hi  | pass | 1 | refused 90 ms | right |
| zoo:limited | long | Hi  | Hi  | pass | 1 | refused 86 ms | right |
| zoo:limited | emoji | Hi  | Hi  | pass | 1 | refused 87 ms | right |
| zoo:limited | emoji-middle | Hi there | Hi there | pass | 1 | refused 94 ms | right |
| zoo:limited | kept | Hi there |  | not run (followed dismiss; keyboard gone) |  |  |  |
| zoo:limited | learned | Hi  | Hi  | pass | 0 | declined 3 ms | right |
| zoo:limited | dismiss | Hi  | Hi so this is what i said | text right; left marked | 0 |  | right |
| safari:textarea | empty | So this is what I wrote.  | So this is what I wrote. | pass | 1 | clean 272 ms | right |
| safari:textarea | end | Hi there. So this is what I wrote.  | Hi there. So this is what I wrote. | pass | 1 | clean 125 ms | right |
| safari:textarea | middle | Hi So this is what I wrote. there | Hi so this is what I wrote. there | pass | 1 | clean 131 ms | right |
| safari:textarea | twice | Hi So this is what I wrote. And again.  | Hi so this is what I wrote. And again. | pass | 2 | clean 130 ms, clean 117 ms | right |
| safari:textarea | key | Hi so this is what i said  | Hi so this is what i said | pass | 1 | clean 121 ms | right |
| safari:textarea | long | Hi We should move the launch to Thursday.  | Hi we should move the launch to Thursday. | pass | 1 | clean 127 ms | right |
| safari:textarea | emoji | Hi See you there 👋  | Hi See you there 👋 | pass | 1 | clean 126 ms | right |
| safari:textarea | emoji-middle | Hi See you there 👋 there | Hi See you there 👋 there | pass | 1 | clean 126 ms | right |
| safari:textarea | kept |  |  | not run (followed dismiss; keyboard gone) |  |  |  |
| safari:textarea | learned | Hi So this is what I wrote.  | Hi so this is what I wrote. | pass | 1 | clean 131 ms | right |
| safari:textarea | dismiss | Hi so this is what i said  | Hi so this is what i said | pass | 0 |  | right |
| safari:controlled | empty | So this is what I wrote.  | So this is what I wrote. | pass | 1 | repaired 338 ms | right |
| safari:controlled | end | Hi there. So this is what I wrote.  | Hi there. So this is what I wrote. | pass | 1 | repaired 296 ms | right |
| safari:controlled | middle | Hi So this is what I wrote. there | Hi so this is what I wrote. there | pass | 1 | repaired 316 ms | right |
| safari:controlled | twice | Hi So this is what I wrote. And again.  | Hi so this is what I wrote. And again. | pass | 1 | repaired 312 ms | right |
| safari:controlled | key | Hi so this is what i said  | Hi so this is what i said | pass | 1 | repaired 300 ms | right |
| safari:controlled | long | Hi We should move the launch to Thursday.  | Hi we should move the launch to Thursday.we should move the launch to  | FAIL (stray tail left; reading under recheck) | 1 | repaired 1508 ms | right |
| safari:controlled | emoji | Hi See you there 👋  | Hi See you there 👋 | pass | 1 | repaired 307 ms | right |
| safari:controlled | emoji-middle | Hi See you there 👋 there | Hi See you there 👋 there | pass | 1 | repaired 310 ms | right |
| safari:controlled | kept |  |  | not run (followed dismiss; keyboard gone) |  |  |  |
| safari:controlled | learned | | | not run yet | | | |
| safari:controlled | dismiss | Hi so this is what i said  | Hi so this is what i said | text right; caret at 3 (before transcript) | 0 |  | displaced |
| safari:uppercase | empty | | | not run yet | | | |
| safari:uppercase | end | | | not run yet | | | |
| safari:uppercase | middle | | | not run yet | | | |
| safari:uppercase | twice | | | not run yet | | | |
| safari:uppercase | key | | | not run yet | | | |
| safari:uppercase | long | | | not run yet | | | |
| safari:uppercase | emoji | | | not run yet | | | |
| safari:uppercase | emoji-middle | | | not run yet | | | |
| safari:uppercase | kept | | | not run yet | | | |
| safari:uppercase | learned | | | not run yet | | | |
| safari:uppercase | dismiss | | | not run yet | | | |

## Open items

- `safari:controlled`, long (600-character) draft: the check reported `repaired`, but the page's last logged value still holds 73 characters of the draft. Every reading wider than 100 characters is cut to Safari's window. The page logs through one `fetch` per input event, about 600 of them, so its last logged entry may be stale. That is under recheck with a forced page report. Until then this row counts as a doubling.
- Dismiss while the draft is up: the text is right, but the field keeps the transcript marked until the next input session unmarks it (`settleLeftDraft`, unchanged from main). In `safari:controlled` the caret sat before the transcript.
- `kept` has not run: in this run it came after the dismiss case, and the keyboard was gone. The case order is now fixed.
