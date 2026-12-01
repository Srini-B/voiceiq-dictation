# 2026-12-01 to 12-02: iPhone drafts in every field

## Why

The keyboard showed the transcript as a draft and swapped in the written
text only in four listed apps, with an Advanced switch for three more. The
owner dictates into Messages, Notes, Mail, WhatsApp, Safari and Chrome
every day and wants the draft everywhere, with no switch. Where a draft
cannot work, the written text goes in once, with no "Kept as heard"
notice. What the keyboard learns is kept per place, never per app.

## What changed

- The app list (`Delivery.draftHosts`, `trialDraftHosts`, `takesDrafts`)
  and the Advanced switch (`SharedStore.triesMoreDraftHosts`) are gone.
  Every prose field gets a draft, except a non-prose field, a selection, a
  transcript with a line break, unreadable context, an input session where
  a draft failed, and a place learned as failing.
- After every write that ends a draft, a check (`DraftCheck`, a value type
  driven by `DraftChecker`) finds out what the field really did and
  repairs it: a refused insert is cleared and typed plain; a stray draft
  beside the written text is moved past and deleted in checked batches;
  anything else stops the check. Keys typed meanwhile are held and go in
  after it.
- Place memory (`DraftPlaces`, `SharedStore.draftPlaces`): a place is the
  host's bundle ID and the field's trait signature. A place with a clean
  swap on record never skips drafts; one that failed in two input sessions
  before it ever worked skips them for 24 hours.
- The app no longer waits for a draft the keyboard will not type: the
  keyboard declines at once (`SharedStore.declinedDraftID`).

## Decisions made during the run (2026-12-02)

- **No verdict from quiet time.** The first version took the last push
  after 50 ms without one as the answer. In a Safari field whose script
  rewrites its value, a 600-character stray draft was then called clean
  (the push showing it never came) or left with 499 characters after 100
  Deletes (the host pushed back the keyboard's emptied copy, 0|0, and the
  page's true state came 108 ms later, after the check had stopped). The
  check now answers only from a push that shows the nudge's -1, or one
  that shows what the keyboard's copy cannot; otherwise it ends
  `unconfirmed`, never `clean`.
- **The +1 is always sent.** A native text view's -1 from after an emoji
  stops between the halves of its UTF-16 pair; the check read that as
  "something else" and stopped with the cursor inside the emoji.
- **A report cut at a word is a window.** Safari reports the text before
  the cursor from a word's start after a move (39 characters).
- **Judging.** Old Safari tabs answered the suite's report request with
  their own value, and the page's per-event log can arrive out of order;
  both looked like doublings. Each page open is its own instance now, and
  a web field is judged by one report sent after the check ends. Expected
  texts are fitted by the keyboard's own `SurroundingText` and compared
  exactly.
- **Place memory.** The first rule (skip after two failing sessions with
  no clean swap in 30 days, for 7 days) turned every page field of a
  browser off for a week after two bad sessions, and a skipped place could
  never show a clean swap to end it. Changed to: a clean swap on record
  keeps drafts on for good; with none, two failing sessions skip for a day.
- **Kept as heard.** A draft kept in a field that then refused it showed
  "Kept as heard" though nothing of it stayed. The notice and the History
  mark now wait for the check, and such a field shows the refusal notice.
- **Notice.** A repair that stops after its Deletes began says "Part of
  what you said may still be in the field".
- Accepted: the check's duration (keys are queued, not cut short);
  dismissing the keyboard with the draft up leaves the transcript marked
  until the next session, with the cursor before it in a script-rewritten
  Safari field; a refusing field ends as it started, with the written text
  in Paste last.

## How it was verified

iOS 27.0 Simulator, iPhone 17 Pro, a new device with no Apple ID, Debug
build with the draft probe. The probe plays the app's part (draft, then
written text) and the keyboard's own code types, swaps, checks and learns.
Each row is judged by the field's real text: the zoo's accessibility value,
or the page's own `value`. `scripts/draft-probe/everywhere.py` reruns it.

Every row below ran on commit 9a2b5938 (keyboard and check code); the
suite's judging of refusing fields was corrected afterwards in the script
and the rows re-judged from their recorded field text. Expected texts are
fitted by the keyboard's own `SurroundingText`; texts are in backticks
with trailing spaces as `·`.

### First tier

| Host | Case | Expected | Field text | Result | Draft shown | Notice | Check (ms) | Caret |
|---|---|---|---|---|---|---|---|---|
| Messages compose | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 88 | right |
| Messages compose | end | `Hi there. So this is what I wrote.` | `Hi there. So this is what I wrote.` | pass | 1 |  | clean 87 | right |
| Messages compose | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 81 | right |
| Messages compose | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 75, clean 82 | right |
| Messages compose | key | `Hi so this is what i saidk` | `Hi so this is what i saidk` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | clean 84 | right |
| Messages compose | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 89 | right |
| Messages compose | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 76 | right |
| Messages compose | emoji-middle | `Hi See you there 👋 there` | `Hi See you there 👋 there` | pass | 1 |  | clean 68 | right |
| Messages compose | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 40 | right |
| Messages compose | learned | `Hi so this is what I wrote.` | `Hi so this is what I wrote.` | pass | 1 |  | clean 75 | right |
| Messages compose | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | pass | 1 | Kept as heard. It's in History |  | not read |
| safari:controlled | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | repaired 215 | right |
| safari:controlled | end | `Hi there. So this is what I wrote.` | `Hi there. So this is what I wrote.` | pass | 1 |  | repaired 190 | right |
| safari:controlled | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | repaired 189 | right |
| safari:controlled | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 1 |  | repaired 186, declined in 3 | right |
| safari:controlled | key | `Hi so this is what i saidk` | `Hi so this is what i saidk` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | repaired 213 | right |
| safari:controlled | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | repaired 1259 | right |
| safari:controlled | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | repaired 271 | right |
| safari:controlled | emoji-middle | `Hi See you there 👋 there` | `Hi See you there 👋 there` | pass | 1 |  | repaired 184 | right |
| safari:controlled | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | repaired 73 | right |
| safari:controlled | learned | `Hi so this is what I wrote.` | `Hi so this is what I wrote.` | pass | 0 |  | declined in 3 | right |
| safari:controlled | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | text right; cursor before the transcript (accepted limit) | 1 | Kept as heard. It's in History |  | displaced |
| safari:textarea | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | unconfirmed 666 | right |
| safari:textarea | end | `Hi there. So this is what I wrote.` | `Hi there. So this is what I wrote.` | pass | 1 |  | clean 78 | right |
| safari:textarea | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 77 | right |
| safari:textarea | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 75, clean 70 | right |
| safari:textarea | key | `Hi so this is what i saidk` | `Hi so this is what i saidk` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | unconfirmed 656 | right |
| safari:textarea | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 85 | right |
| safari:textarea | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 81 | right |
| safari:textarea | emoji-middle | `Hi See you there 👋 there` | `Hi See you there 👋 there` | pass | 1 |  | clean 71 | right |
| safari:textarea | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 41 | right |
| safari:textarea | learned | `Hi so this is what I wrote.` | `Hi so this is what I wrote.` | pass | 1 |  | clean 78 | right |
| safari:textarea | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | pass | 1 | Kept as heard. It's in History |  | right |
| safari:uppercase | empty | `SO THIS IS WHAT I WROTE.` | `SO THIS IS WHAT I WROTE.` | pass | 1 |  | repaired 255 | right |
| safari:uppercase | end | `HI THERE. SO THIS IS WHAT I WROTE.` | `HI THERE. SO THIS IS WHAT I WROTE.` | pass | 1 |  | repaired 183 | right |
| safari:uppercase | middle | `HI SO THIS IS WHAT I WROTE. THERE` | `HI SO THIS IS WHAT I WROTE. THERE` | pass | 1 |  | repaired 182 | right |
| safari:uppercase | twice | `HI SO THIS IS WHAT I WROTE. AND AGAIN.` | `HI SO THIS IS WHAT I WROTE. AND AGAIN.` | pass | 1 |  | repaired 194, declined in 5 | right |
| safari:uppercase | key | `HI SO THIS IS WHAT I SAIDK` | `HI SO THIS IS WHAT I SAIDK` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | repaired 200 | right |
| safari:uppercase | long | `HI WE SHOULD MOVE THE LAUNCH TO THURSDAY.` | `HI WE SHOULD MOVE THE LAUNCH TO THURSDAY.` | pass | 1 |  | repaired 1417 | right |
| safari:uppercase | emoji | `HI SEE YOU THERE 👋` | `HI SEE YOU THERE 👋` | pass | 1 |  | repaired 210 | right |
| safari:uppercase | emoji-middle | `HI SEE YOU THERE 👋 THERE` | `HI SEE YOU THERE 👋 THERE` | pass | 1 |  | repaired 188 | right |
| safari:uppercase | kept | `HI SO THIS IS WHAT I SAID KTHERE` | `HI SO THIS IS WHAT I SAID KTHERE` | pass | 1 | Kept as heard. It's in History | repaired 74 | right |
| safari:uppercase | learned | `HI SO THIS IS WHAT I WROTE.` | `HI SO THIS IS WHAT I WROTE.` | pass | 0 |  | declined in 2 | right |
| safari:uppercase | dismiss | `HI SO THIS IS WHAT I SAID` | `HI SO THIS IS WHAT I SAID` | text right; cursor before the transcript (accepted limit) | 1 | Kept as heard. It's in History |  | displaced |
| zoo:limited | empty | `` | `` | pass | 1 | This field didn't take it. Paste last has it | refused 322 | right |
| zoo:limited | end | `Hi there.·` | `Hi there.·` | pass | 1 | This field didn't take it. Paste last has it | refused 34 | right |
| zoo:limited | middle | `Hi there` | `Hi there` | pass | 1 | This field didn't take it. Paste last has it | refused 35 | right |
| zoo:limited | twice | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 32, declined in 3 | right |
| zoo:limited | key | `Hi k` | `Hi k` | pass | 1 | This field didn't take it. Paste last has it; This field didn't take it. Paste last has it | refused 74 | right |
| zoo:limited | long | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 48 | right |
| zoo:limited | emoji | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 41 | right |
| zoo:limited | emoji-middle | `Hi there` | `Hi there` | pass | 1 | This field didn't take it. Paste last has it | refused 40 | right |
| zoo:limited | kept | `Hi so this is what i said there` | `Hi so this is what i said there` | pass | 1 | Kept as heard. It's in History | clean 36 | right |
| zoo:limited | learned | `Hi·` | `Hi·` | pass | 0 |  | declined in 4 | right |
| zoo:limited | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | text right; left marked (accepted limit) | 1 | Kept as heard. It's in History |  | right |
| zoo:refusing | empty | `` | `` | pass | 1 | This field didn't take it. Paste last has it | refused 340 | right |
| zoo:refusing | end | `Hi there.·` | `Hi there.·` | pass | 1 | This field didn't take it. Paste last has it | refused 34 | right |
| zoo:refusing | middle | `Hi there` | `Hi there` | pass | 1 | This field didn't take it. Paste last has it | refused 38 | right |
| zoo:refusing | twice | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 40, declined in 5 | right |
| zoo:refusing | key | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it; This field didn't take it. Paste last has it | refused 81 | right |
| zoo:refusing | long | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 27 | right |
| zoo:refusing | emoji | `Hi·` | `Hi·` | pass | 1 | This field didn't take it. Paste last has it | refused 34 | right |
| zoo:refusing | emoji-middle | `Hi there` | `Hi there` | pass | 1 | This field didn't take it. Paste last has it | refused 32 | right |
| zoo:refusing | kept | `Hi so this is what i said there` | `Hi so this is what i said there` | pass | 1 | Kept as heard. It's in History | clean 23 | right |
| zoo:refusing | learned | `Hi·` | `Hi·` | pass | 0 |  | declined in 1 | right |
| zoo:refusing | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | text right; left marked (accepted limit) | 1 | Kept as heard. It's in History |  | right |
| zoo:textField | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 82 | right |
| zoo:textField | end | `Hi there. So this is what I wrote.` | `Hi there. So this is what I wrote.` | pass | 1 |  | clean 71 | right |
| zoo:textField | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 80 | right |
| zoo:textField | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 81, clean 79 | right |
| zoo:textField | key | `Hi so this is what i saidk` | `Hi so this is what i saidk` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | clean 88 | right |
| zoo:textField | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 75 | right |
| zoo:textField | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 71 | right |
| zoo:textField | emoji-middle | `Hi See you there 👋 there` | `Hi See you there 👋 there` | pass | 1 |  | clean 77 | right |
| zoo:textField | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 30 | right |
| zoo:textField | learned | `Hi so this is what I wrote.` | `Hi so this is what I wrote.` | pass | 1 |  | clean 77 | right |
| zoo:textField | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | text right; left marked (accepted limit) | 1 | Kept as heard. It's in History |  | right |
| zoo:textView | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 87 | right |
| zoo:textView | end | `Hi there. So this is what I wrote.` | `Hi there. So this is what I wrote.` | pass | 1 |  | clean 75 | right |
| zoo:textView | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 133 | right |
| zoo:textView | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 90, clean 91 | right |
| zoo:textView | key | `Hi so this is what i saidk` | `Hi so this is what i saidk` | pass | 1 | Kept as heard. It's in History; Kept as heard. Paste last has it written | clean 122 | right |
| zoo:textView | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 107 | right |
| zoo:textView | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 76 | right |
| zoo:textView | emoji-middle | `Hi See you there 👋 there` | `Hi See you there 👋 there` | pass | 1 |  | clean 70 | right |
| zoo:textView | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 39 | right |
| zoo:textView | learned | `Hi so this is what I wrote.` | `Hi so this is what I wrote.` | pass | 1 |  | clean 79 | right |
| zoo:textView | dismiss | `Hi so this is what i said` | `Hi so this is what i said` | text right; left marked (accepted limit) | 1 | Kept as heard. It's in History |  | right |

"Draft shown" counts drafts the keyboard marked. `refused`: the field took
neither the swap nor the plain insert and is exactly as before the
dictation; the written text is in Paste last. `zoo:limited` takes 12
UTF-16 units, so the key in the `key` case goes in. Dismiss rows keep the
transcript marked until the next session (accepted, as on main).

The Caret column of the refusing and limited rows is judged against the
expected text as these fields take it (`pieces_taken`). An earlier judge
expected the caret where the field started and marked five rows
"displaced"; the carets read were after the text the field kept (26 after
the kept transcript and its space, 4 after `Hi k`, 25 after a dismissed
draft). The two refusal notices in the `key` rows came from the check and
again from the written text's arrival; since `232c8ce1` only the second
one shows, once Paste last has the text.

### Real path through the app

Whole dictations through the keyboard's mic key, the app's coordinator with
a simulated transcript (heard "so this is what i said", written "So this is
what I wrote." after 900 ms, no API key), the app's draft offer and
delivery, and the keyboard's swap and check (`scripts/draft-probe/realpath.py`).
Each field starts as "Hi ".

| Host | Runs | Field text (read from outside) | Draft shown | Check |
|---|---|---|---|---|
| zoo:textView | 2, back to back | `Hi so this is what I wrote. So this is what I wrote.` | 1 each | clean, clean 120 |
| Messages compose | 1 | `Hi so this is what I wrote.` | 1 | clean 77 |
| zoo:refusing | 1 and 2, new sessions | `Hi·` each | 1 each | refused 54, refused 31 |
| zoo:refusing | 3, learned place | `Hi·` | 0 | declined |

The declined run, from the keyboard's probe log (seconds): mic stop
287.870, draft declined 287.890, written text typed 288.818. The app's
session log reads "draft declined by the keyboard after 30 ms". The 0.93 s
from stop to written text is the simulated writing time; the 0.6 s draft
wait is not spent. A refusing field takes the written text neither, so it
ends as it started, with one refusal notice per dictation.

### Second tier

Cases `empty`, `middle`, `twice`, `long`, `emoji` and `kept` in ten more
hosts. The zooweb rows ran again on `a4cee41f`; `zoo:controlled` `twice`
and `long` ran again after a test run disturbed the Simulator.

| Host | Case | Expected | Field text | Result | Draft shown | Notice | Check (ms) | Caret |
|---|---|---|---|---|---|---|---|---|
| Messages search | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 67 | right |
| Messages search | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 70 | right |
| Messages search | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 71, clean 79 | right |
| Messages search | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 84 | right |
| Messages search | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 69 | right |
| Messages search | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 31 | right |
| Settings search | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 69 | right |
| Settings search | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 69 | right |
| Settings search | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 68, clean 67 | right |
| Settings search | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 63 | right |
| Settings search | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 61 | right |
| Settings search | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 26 | right |
| safari:contenteditable | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | unconfirmed 658 | right |
| safari:contenteditable | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 78 | right |
| safari:contenteditable | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 75, clean 74 | right |
| safari:contenteditable | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 89 | right |
| safari:contenteditable | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 76 | right |
| safari:contenteditable | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 42 | right |
| zoo:controlled | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 83 | right |
| zoo:controlled | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 72 | right |
| zoo:controlled | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 81, clean 75 | right |
| zoo:controlled | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 84 | right |
| zoo:controlled | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 70 | right |
| zoo:controlled | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 40 | right |
| zoo:reformatting | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 80 | right |
| zoo:reformatting | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 80 | right |
| zoo:reformatting | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 72, clean 76 | right |
| zoo:reformatting | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 86 | right |
| zoo:reformatting | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 66 | right |
| zoo:reformatting | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 17 | right |
| zoo:search | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 84 | right |
| zoo:search | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 81 | right |
| zoo:search | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 74, clean 76 | right |
| zoo:search | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 84 | right |
| zoo:search | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 76 | right |
| zoo:search | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 37 | right |
| zoo:swiftUITextEditor | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 81 | right |
| zoo:swiftUITextEditor | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 81 | right |
| zoo:swiftUITextEditor | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 82, clean 74 | right |
| zoo:swiftUITextEditor | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 82 | right |
| zoo:swiftUITextEditor | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 63 | right |
| zoo:swiftUITextEditor | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 34 | right |
| zoo:swiftUITextField | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | clean 82 | right |
| zoo:swiftUITextField | middle | `Hi so this is what I wrote. there` | `Hi so this is what I wrote. there` | pass | 1 |  | clean 78 | right |
| zoo:swiftUITextField | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 81, clean 75 | right |
| zoo:swiftUITextField | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 86 | right |
| zoo:swiftUITextField | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | clean 77 | right |
| zoo:swiftUITextField | kept | `Hi so this is what i said kthere` | `Hi so this is what i said kthere` | pass | 1 | Kept as heard. It's in History | clean 32 | right |
| zooweb:controlled | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | repaired 171 | right |
| zooweb:controlled | middle | `Hi so this is what I wrote. there` | `Hi  so this is what I wrote.there` | spacing differs (stale caret from the host) | 1 |  | repaired 178 | right |
| zooweb:controlled | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 1 |  | repaired 179, declined in 1 | right |
| zooweb:controlled | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | repaired 1279 | right |
| zooweb:controlled | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | repaired 180 | right |
| zooweb:controlled | kept | `Hi so this is what i said kthere` | `Hi  so this is what i saidkthere` | spacing differs (stale caret from the host) | 1 | Kept as heard. It's in History | repaired 102 | right |
| zooweb:textarea | empty | `So this is what I wrote.` | `So this is what I wrote.` | pass | 1 |  | unconfirmed 659 | right |
| zooweb:textarea | middle | `Hi so this is what I wrote. there` | `Hi  so this is what I wrote.there` | spacing differs (stale caret from the host) | 1 |  | clean 127 | right |
| zooweb:textarea | twice | `Hi so this is what I wrote. And again.` | `Hi so this is what I wrote. And again.` | pass | 2 |  | clean 70, clean 76 | right |
| zooweb:textarea | long | `Hi we should move the launch to Thursday.` | `Hi we should move the launch to Thursday.` | pass | 1 |  | clean 70 | right |
| zooweb:textarea | emoji | `Hi See you there 👋` | `Hi See you there 👋` | pass | 1 |  | unconfirmed 656 | right |
| zooweb:textarea | kept | `Hi so this is what i said kthere` | `Hi  so this is what i saidkthere` | spacing differs (stale caret from the host) | 1 | Kept as heard. It's in History | clean 65 | right |

The zoo's web view (`zooweb`) sets the caret mid-text by script when the
field takes focus, and the host still tells the keyboard the caret is at
the end (`'Hi there'|''` with the caret really at 3). Before `a4cee41f`
the check stopped there, and in `zooweb:controlled` `middle` the stray
draft stayed beside the written text (`Hi  so this is what I wrote. so
this is what i saidthere`). Now the check reads the text around the swap
from the field and repairs it (rows run on `a4cee41f`). `84c8763b` adds
that the text around must join to the copy's text; in these rows both
join to `Hi there`, but the rows were not run again on it. The spacing is fitted to the stale caret, as main's
plain insert is. Safari reports the same page's caret correctly. This does
not close the stale-caret case: review found that a stale caret with the
dictated words already after the cursor still deletes them without a read
from the field (`Ok| ok`, stale copy `Ok ok|`, draft ` ok`, written ` Ok.`:
the field holds `Ok Ok.| ok`, which fits the stray state through the
word-cut window rule, and the check deletes ` ok`). Open, High.

### Tests and Release build, 2026-12-02 04:00 to 04:10 IST

CI does not run the keyboard tests; this is the record of them. All ran in
the Mac queue on the Simulator device used for the suite.

| What | Command | Source | Result |
|---|---|---|---|
| Keyboard tests | `xcodebuild test -project VoiceIQ.xcodeproj -scheme VoiceIQiOS -configuration Debug -destination "platform=iOS Simulator,id=<device>" -derivedDataPath build/probe -only-testing:KeyboardTests` | `7eebb6af` plus the expected-failure test of this entry's commit | 66 tests, 0 failures; 1 expected failure (the open stale-caret case) |
| Core tests | `swift test --package-path VoiceIQCore` | `7eebb6af` | 423 tests, 1 skipped, 0 failures |
| Release build | `xcodebuild build -project VoiceIQ.xcodeproj -scheme VoiceIQiOS -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/release CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM=` | `7eebb6af` | BUILD SUCCEEDED |
| Probe symbols | `nm` and `strings -a` on `VoiceiQ` and `VoiceIQKeyboard` for `DraftProbe`, `SimulatedTranscription`, `VIQProbe` | Release build above | 0 matches in each |

The two stale-copy examples (`Hi XYZ|abcthere `, `Ok Yes.| yes please`)
fail on the `a4cee41f` rule (the user's `abc` and ` yes` are deleted,
outcome `repaired`) and pass on `84c8763b`. Private API the shipped
keyboard uses: KVC `markedText` on the proxy (the check's readings), and
the ivars `_controllerState`, `_textInputTraits`, `_auxMask` (the place's
field kind).

Marked text at the check's 50 ms reading: in the 246 accepted swaps
(clean, repaired, unconfirmed) whose trace has that reading, the private
`markedText` read was nil every time (none was empty, none had a value).
The only values seen were in 40 pushes, all in refused checks
(`zoo:refusing` 24, `zoo:limited` 16), each the draft's length.

### Place memory

| Order and step | Field text | Result | Draft shown | Check or decline (ms) |
|---|---|---|---|---|
| failures first, 1: session 1 fails and repairs | `Hi so this is what I wrote.` | pass | 1 | repaired 232 |
| failures first, 2: session 2 gets a draft and fails again | `Hi so this is what I wrote.` | pass | 1 | repaired 260 |
| failures first, 3: session 3 gets no draft | `Hi so this is what I wrote.` | pass | 0 | declined in 4 |
| failures first, 4: the plain textarea, same place, gets no draft | `Hi so this is what I wrote.` | pass | 0 | declined in 2 |
| failures first, 5: session 5 gets no draft | `Hi so this is what I wrote.` | pass | 0 | declined in 2 |
| clean first, 1: a clean swap in the plain textarea | `Hi so this is what I wrote.` | pass | 1 | clean 87 |
| clean first, 2: session 2 fails and repairs | `Hi so this is what I wrote.` | pass | 1 | repaired 217 |
| clean first, 3: session 3 gets a draft and fails again | `Hi so this is what I wrote.` | pass | 1 | repaired 223 |
| clean first, 4: session 4 still gets a draft | `Hi so this is what I wrote.` | pass | 1 | repaired 221 |

### Timing

From each nudge move to the host's report that shows it (ms):

| Host | -1 → report | +1 → report | Check |
|---|---|---|---|
| Messages compose | 5–23, median 16 | 5–14 | clean 40–89 |
| zoo text view | 7–69, median 13 | 4–14 | clean 39–133 |
| zoo text field | 6–14 | 6–10 | clean 30–88 |
| Safari textarea | 10–20 | 7–37 | clean 41–87; unconfirmed 656–666 (2 rows) |
| Safari, script-rewritten | 11–88 (long drafts up to 241 in earlier runs) | 9–19 | repaired 73–271; 600 characters 1069–1887 |
| Safari, upper-casing | 13–115 | 11–20 | repaired 74–255; 600 characters 1417 |
| zoo refusing, limited | 5–12 | 5–13 | refused 27–81 (first after launch 322–340) |

The host's push after a refused insert came 5 to 14 ms after the insert
(16 rows). The long-draft row in the script-rewritten Safari field ran 10
times with the page's per-event log on and 3 times with it off: all 13
exact. About 120 checks took their answer from a report that showed the
nudge's -1; in every one the field's real text matched the verdict.

Two `unconfirmed` rows (Safari textarea, `empty` and `key`): Safari sent
no report for the -1 until after the +1; the field was exact and the
check learned nothing.
