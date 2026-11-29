# 2026-11-30: screen context reads the windows and tabs you look at

## Question

cyron switches windows while dictating to look things up, and asked what
screen context sends then. Before this change it read the front window at
dictation start and again 0.5 s after each switch to another app. A switch
to another window or tab of the same app read nothing. It kept the first
read and the three most recent, split the 6,000 characters equally and
took each read's lines from the top, so the bottom of a long page was
lost. A read whose OCR was still running at key-up was dropped.

The request: also read on a window or title change inside one app, keep
the window dictated into and the most recent looks, give the first a
larger share, do not lose the last look, keep the 6,000 characters, and do
not slow dictation (TextEdit gate p90 at most 3.0 s).

## What changed

- **Which windows are read.** `ScreenContextCollector` looks at the front
  window every 0.25 s (its number and title, so a browser tab or a chat
  channel counts) and `ScreenReads` decides: the first window at once, any
  other window or title after 0.5 s in front, and a window that stays in
  front again after 2 s, in case it was scrolled. Rapid switching reads
  nothing, and one read runs at a time.
- **Which are kept.** The window dictated into and the seven most recent
  others. Going back to a window adds its new lines to the page already
  held.
- **The last look.** Key-up no longer drops a read in progress. The
  writing request waits for it at most 0.3 s after the transcript is
  ready, which is time the speech model was using anyway.
- **What is sent.** The window dictated into as its lines, as before. A
  window looked at as its names and identifiers only, and only when it
  shows a name or identifier that was said. The first window's share of
  the 6,000 characters counts double. A page too long for its share keeps
  the lines that hold something said, then lines from the top.
- With one window, the writing request is byte for byte what it was.

## Why names and identifiers, not lines

The first version sent each looked-at window as lines, like the first
window. Claude Fable 5.2 scored it blind against main on 25 dictations
with a lookup (3 calls each): main 58.1, lines 86.6. Its notes named two
failures that the measured score had missed.

- The writing model (GPT-6 Luna) copied words from the looked-at window
  that nobody said: a file path in front of a test's name, "booked on
  tomorrow's 7 AM truck" for "leaves tomorrow morning", "Nov 4" for "the
  4th".
- It left out the opening sentence of a dictation when a looked-at window
  showed the same facts. On one case that was 6 of 36 calls, against 0 of
  36 on main.

Sending only the words that start with a capital or read as an
identifier, a path or a code removes the sentences that were copied, and
shortens a long chat or sheet to between a third and two thirds. The
second failure turned out to depend on the wording and order of the
prompt more than on its content. Each row is the number of calls that
lost the opening sentence, on the two dictations that showed it (24 or 36
calls each; rows out of 36 are one of the two):

| Prompt | Lost |
| --- | --- |
| Names only, looked-at windows after the first window | 4 of 48 |
| The same, said words kept beside the names | 23 of 36 |
| The same, looked-at windows unrelated to the dictation | 44 of 48 |
| Names only, looked-at windows before the first window (shipped) | 0, 0, 1 and 0 of 48 in four runs |
| Shipped order, label reworded two ways | 3 and 4 of 48 |
| Shipped order, every number kept after a name | 19 of 48 |
| One window, the longer introduction | 3 of 72 |
| One window, main's introduction (shipped) | 0 of 72 |

So the looked-at windows come first, their label and the longer
introduction keep their measured wording, the longer introduction is sent
only when another window was looked at, and a window that shows nothing
that was said is left out.

Two more rules came from the same runs. An identifier that the transcript
has letter for letter in other words says so beside it:
`dlt_template_id (RAW's "DLT Template ID" is this)`. Without it the
writing model kept the heard words in most calls; a separate list of such
pairs fixed those and made it stop correcting the near misses that were
not on the list. And a number that was said stays beside its name
("Rua das Flores 118"), because without it the writing model removed the
number from what was said.

## Measured

`eval/dictation/windows.py`, GPT-6 Luna, STT-3.7 Realtime transcripts of
synthetic voices. The measured score is the share of looked-up spellings
written exactly, 0 for a screen word nobody said, halved when a sentence
is missing.

| Cases | main | this change |
| --- | --- | --- |
| 25 tuned on, 4 calls each | 44.9 | 99.3 |
| 12 held out, first batch, 3 calls each | 39.4 | 90.0 |
| 12 held out, second batch, 3 calls each | 32.5 | 90.3 |

Claude Fable 5.2, the scorer of record, scored the same calls blind (344
texts from both builds, shuffled, in a thread that knew neither build):

| Cases | main | this change |
| --- | --- | --- |
| 25 tuned on, 100 calls | 58.3 | 97.4 |
| 12 held out, first batch, 36 calls | 63.8 | 89.4 |
| 12 held out, second batch, 36 calls | 55.6 | 90.1 |

Of the 172 texts from this change, 142 scored 90 or more, against 42 of
172 from main.

The scorer flagged one case in the second held-out batch whose reference
ended with a clause the speech model never returned ("so please call her
before you go over"), and charged 25 for it on all six texts. The table
keeps those scores. With the reference cut to what was transcribed, as it
now is in `windows_cases.json`, that batch is 57.7 on main and 92.2 here.

What still scores under 90 here, by the scorer's notes: an identifier
left as heard when the speech model split it into plain words
("fix ledger rounding paise" for `fix/ledger-rounding-paise`,
"reservation expiry cron" for `reservation-expiry-cron`), an address
whose unit and street numbers ran together ("Unit 762" for "Unit 7, 62"),
a path heard as one name, an opening line that reads like a heading
dropped, and once a spoken word replaced by the screen's ("eu-west-2" for
"London").

Other checks:
- With every looked-at window swapped for an unrelated one (`--glance`),
  1 of 72 calls left out a sentence, against 3 of 72 on main.
- The 38 prompts of the D1 to D4 eval are byte for byte main's, so those
  scores cannot move.
- `PromptV1.screenContext` on eight pages of 12,000 characters takes
  7.6 ms on the Mac mini (M2).

## Held-out cases, and how blind they are

Another thread wrote both held-out batches. The first batch's reach check
(no model call) showed two losses in how screen text was picked, and its
first model run a third, and I fixed all three: a whole identifier now
outweighs shared word endings when a long page is cut, punctuation inside
a name stays ("Dr."), and a said number stays beside its name. Those
cases are no longer blind, so the table gives the first batch's score from
before the third fix. The second batch was scored once, after the code was
frozen. I saw its reach list (two spellings not sent) and changed nothing
for it.

## Known gaps

- A said name that sounds like another name on a looked-at window can be
  written as the screen's. With a calendar that showed Sandhya Bharadwaj,
  "I spoke to Sandy" became "Sandhya" in 12 of 12 calls here and 0 of 12
  on main. "Sandy from the wedding party called" became "Sandhya" in 12
  of 12 on main and 0 of 12 here, where a five-letter name that opens a
  sentence does not bring its window in. Karen beside a window's Kiran,
  and Rita beside Reetha, stayed as said in 8 of 8 calls on both, in
  either position.
- A name that opens a sentence has only its sound to mark it as a name,
  and counts only from six letters ("Kalivani will send it" finds
  Kalaivani; a five-letter name there does not find its window). A review
  bot found that such names were not counted at all. The fix changes none
  of the 98 prompts behind the scores above.
- A looked-at window whose only said name the speech model mangled past
  its sound ("Tagh Omerchu" for Tadhg Ó Murchú) counts as unrelated and is
  left out.
- A long number with no letter in it (an account or acknowledgement
  number) and an address that starts with its number are not sent from a
  looked-at window. The second held-out batch has one of each.
- A looked-at window's small-letter words are not sent unless they sound
  like a said word, so a lowercase command name heard as other words
  ("engine x") is not corrected from another window.
- The opening sentence of a dictation that reads like a heading ("Standup
  update for today.", "Notes for the client review.") is sometimes
  dropped, on main as well: 3 of 136 calls on main and 3 of 136 here over
  the tuned and first held-out cases.
- The eval's pages are an ideal read of each window. Vision OCR on a real
  window can lose accents and adds window chrome.

## Decisions I made that cyron may want to veto

- Seven looked-at windows are kept (it was three), and a window that stays
  in front is read again every 2 s at first, then less often.
- A looked-at window is sent as names and identifiers, not sentences, and
  not at all when nothing on it was said.
- The wait for a read in progress is 0.3 s at most, inside the time the
  transcript takes, not at key-up.
