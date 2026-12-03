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
  nothing, and one read runs at a time. The window in front at the start
  is the one dictated into even when its read fails.
- **Which are kept.** The window dictated into and the seven most recent
  others. Going back to a window adds its new lines to the page already
  held.
- **The last look.** Key-up no longer drops a first read of a window that
  is in progress. It may finish until 0.7 s after key-up, which is about
  when the transcript arrives, and the writing request waits for it until
  then at most. A read that has already run 1.5 s at key-up is stopped,
  as before.
- **What is sent.** The window dictated into as its lines, as before.
  When every name and identifier the transcript has is paired with a
  window's spelling or shown by a window as written, the windows looked
  at are not sent: only one sentence per spelling the transcript has
  another way (`RAW's "ZEP4410" is ZEP-4410.`). Otherwise a window looked
  at goes as its names and identifiers only, and only when it shows a
  name or identifier that was said (see "Dictations that tell what a
  window shows"). The first window's share of
  the 6,000 characters counts double. A page too long for its share keeps
  the lines that hold something said, then lines from the top.
- When no other window is sent, the writing request is byte for byte what
  it was, for a window of any length.
- **The echo guard.** `ValidationGate.droppingEcho` also drops a line
  number the writer adds after the field's own, and a whole earlier line
  of the field written again. See "What the reviews found".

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

The runs' outputs and the scorer's files are not in the repository:
`eval/dictation/results/` is ignored, as for the other evals. The code was
changed after the scored runs (see "What the reviews found"). After the
first review's fixes all 97 prompts of the cases (49, and 48 with
`--glance`) were byte for byte those of the scored build. The second
review's fixes change 8 of them: a tab of the window dictated into no
longer repeats the lines that window shows. The cases are scored again
before merge.

The blind scoring of this change follows on the head merged with #226
(see "Dictations that tell what a window shows").

Other checks:
- With every looked-at window swapped for an unrelated one (`--glance`),
  1 of 72 calls left out a sentence, and 1 of 72 on main with the same
  windows.
- The 38 prompts of the D1 to D4 eval are byte for byte main's, so those
  scores cannot move. So are 300 of 300 random one-window prompts, 193 of
  them from a window over 6,000 characters.
- `echo.py`, 39 cases × 3, six of them with two looked-at windows: the
  writer repeated the field's text in 1 of 117 calls and 0 of 117 were
  inserted.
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

## Latency gate

TextEdit, signed and notarized builds in test mode with screen context on,
key-up to the last change of the text, on the M2 Mac mini. Thirteen timed
dictations a run after one warm-up, runs interleaved (0.8.0, branch,
branch, 0.8.0), p90 by linear interpolation. The bar is 3.0 s.

| Build | p50 | p90 | max |
| --- | --- | --- | --- |
| 0.8.0 (94), 26 dictations | 2308 ms | 2512 ms | 2619 ms |
| This change at f600fff1, 26 dictations | 2304 ms | 2546 ms | 3648 ms |

A second run measured the wait counted from key-up, at a3ffc6b0, the same
way with 13 timed dictations a build. Times are the app's own, key-up to
done; the harness's p90 was 2561 ms for the branch and 2495 ms for 0.8.0.

| Build | p50 | p90 | max |
| --- | --- | --- | --- |
| 0.8.0 (94), 13 dictations | 2317 ms | 2578 ms | 2647 ms |
| This change at a3ffc6b0, 13 dictations | 2337 ms | 2601 ms | 2784 ms |

The 2784 ms had a transcript that took 1079 ms; nothing waited for the
screen. In that run the branch's first read finished 2 min 47 s after
launch, so only its last six dictations had screen text. Those took 2311
to 2607 ms. After five other launches that night (three of 0.8.0, two of
the branch at f600fff1) the first read finished after 47 to 60 s, and
after a later launch of a3ffc6b0 after about 70 s. Both builds stop a
read at key-up, so one launch is no evidence that the branch warms up
later, and it is not explained. The first two dictations after launch took
2328 and 2157 ms on the branch (2196 and 2223 ms on 0.8.0): the read that
cost 0.3 s in the first run is now stopped.

Twelve more dictations turned to a dense window (8,930 characters, read in
826 to 853 ms) just before key-up. They took 2288 to 2641 ms. With the
window in front 0.55 s before key-up, no read begins: half a second of
settling and the quarter-second tick pass key-up. With it in front 0.85 s
before, the page arrived in time in 3 of 6 and the read was stopped in the
other 3, one of them 52 ms short. The four waits logged were 21, 42, 64
and 105 ms, and each ended within 0.71 s of key-up. The reducer changed
after a3ffc6b0 (which window is read, and under which title); `stop`, the
wait and its bound did not.

Six live dictations with other windows on that build took "INV-77231",
"ZEP-4410", "Halvorsen" and "PO-55812" from the windows, and none began
with another line's text or number. Both dictations that told what a tab
showed before asking for something lost their opening: see "Open before
merge".

The 3648 ms was one writer call that took 2885 ms. The call started 18 ms
after the transcript, so nothing waited for the screen. The same clip's
call took 2159 ms in the branch's other run and 1754 and 1788 ms on 0.8.0;
the median writer call was the same on both builds (1609 to 1639 ms). The
branch's prompt was about 2.2 KB larger, since it now holds the text of
a read that 0.8.0 dropped.

In the first minute after launch no OCR finished on that Mac, on either
build (0.8.0's first read took 5.8 s, the branch's 21 and 40 s). The branch
waited its 0.3 s for them, and its first two dictations took 2532 and
2567 ms against 2216 and 2221 ms. That is why a read that has run 1.5 s
is now stopped at key-up. After that minute a read took 145 to 255 ms.

Three live dictations with other windows, on the branch build: both
Safari tabs were read and the writer took "INV-77231", "ZEP-4410" and a
name from them; a second TextEdit document was read and gave "Halvorsen",
"Thirumalai Venkataraman" and "PO-55812"; a document turned to 1.0 s
before key-up was read 0.32 s before it and gave "KB-30917". Two faults
showed. The writer inserted the line above the cursor before the first
dictation (see below). And it wrote "Siobhan Ni FhJAOJA" for a name the
second document showed as "Siobhan Ní Fhaoláin": the OCR's reading of the
accented name, most likely, which is the last of the known gaps.

## Dictations that tell what a window shows

A dictation that tells what a looked-at window shows and then asks for
something, into numbered notes, loses what it told. The live clip was "Okay,
so I just checked the invoice for Rasmussen Logistics. That's invoice 77231,
and the ticket ZEP4410 is assigned to Oyelaran Adebayo. So please follow up
with them before Thursday and copy the finance team on it." The signed
build wrote only the request, or left out the first sentence, in 2 of 2.
The same prompt outside the app, 24 calls each on GPT-6 Luna, counting
answers without the invoice or the ticket number:

| Prompt | Lost |
| --- | --- |
| main, the notes window only | 8 of 24 |
| main, the two tabs read as it reads another app | 2 of 24 |
| this change, the notes window only | 10 of 24 |
| this change, the two tabs | 18 of 24 |

`windows_cases.json` now has 13 such cases: 9 tuned (`narrated_*`, the
live clip among them) and 4 held out (`narrated_held_*`, not run yet).
Four prompt forms were measured on them and on the 25 older tuned cases,
on this branch's base and on a scratch merge with #226 (at 49b36da6),
which changes the writer's rules about keeping what was said:

- A: this branch as pushed, the looked-at windows' names and identifiers
  in a labelled block.
- F: no block. After the longer introduction, one sentence per spelling
  the transcript has another way (`RAW's "ZEP4410" is ZEP-4410.`), paired
  by letters and digits for identifiers and by sound for names.
- G: F's sentences plus a labelled block of the identifiers on lines that
  hold something said and are not paired.
- J: F when every name and identifier the transcript has is paired or
  shown by a window as written, A otherwise.

The 9 narrated cases, 6 rounds (54 calls). Main sends no looked-at
window, so its score counts the spellings only the lookups show as
missed.

| Form | Base: calls leaving a sentence out | Base: mean | With #226: out | With #226: mean |
| --- | --- | --- | --- | --- |
| main | 0 and 1 of 54 | 58.3 and 57.4 | 0 of 54 (#226 alone) | 59.3 |
| A | 6 of 54 | 88.0 | 3 of 54 | 96.3 |
| F | 1 of 54 | 98.8 | 0 of 54 | 100.0 |
| G | 7 and 6 of 54 | 88.0 and 89.5 | 0 of 54 | 100.0 |
| J | 6 and 2 of 54 | 90.1 and 96.9 | 0 and 0 of 54 | 100.0 and 100.0 |

The 25 older tuned cases, 3 rounds (75 calls):

| Form | Base: out | Base: mean | With #226: out | With #226: mean |
| --- | --- | --- | --- | --- |
| main | | 46.2 | | |
| A | 2 of 75 | 98.2 | 0 of 75 | 99.3 |
| F | 0 of 75 | 94.4 | 1 of 75 | 94.5 |
| G | 0 of 75 | 89.7 | 0 of 75 | 91.2 |
| J | 1 of 75 | 98.7 | 0 of 75 | 100.0 |

Commands, from `eval/dictation` of the `screen-context-narrated-forms-wip`
branch at 57d1bee3, which has a `--form` switch (the merge's runs add
`--promptdump` with the merge's build, and main's run uses
`--as-main` with main's build):

```
python3 windows.py n_J --rounds 6 --workers 4 --only narrated_ --form J
python3 windows.py o_J --rounds 3 --workers 4 --only tab_ window_ app_ long_ scroll_ many_ late_ control_ --form J
python3 windows.py n_main --rounds 6 --workers 4 --only narrated_ --as-main MAIN_PROMPTDUMP
```

What the runs show:

- Under main's writer rules, any second labelled block costs opening
  sentences, names or not: G's block held only identifiers and still left
  a sentence out in 6 and 7 of 54 calls, as A's names did in 6.
- Bare identifiers in a block get values nobody said written: G wrote the
  block's full pod name for the one said in 3 of 75 older calls (each
  scored 0), and with #226 also another booking reference in 2; with
  #226, A's and G's blocks made the writer put "INV-" before a spoken
  invoice number in 5 of 54 calls each.
- F alone fails the older cases: a spelling the transcript has past
  pairing ("parse_json_line" for parse_gstin_line, "Doc" for Đặng) needs
  the names block. J sends the block only then; it picks A in 6 of the 34
  tuned cases.
- With #226, J left no sentence out in 108 narrated calls and 75 older
  ones. On this branch's base it does not meet the narrated bar.

What was done, on 2 December: #226 merged to main, main was merged into
this branch, and J became the code (`PromptV1.screenContext`,
`screenPairs`, `screenNames`, `SpokenWords.pairs` and `unsettled`). The
introduction and the field rules are #226's; the introduction sent with
other windows is #226's with this change's sentences about spellings
heard by ear. `windows.py` asks the writer once more without the field
when #226's check says so, as the app does. The held-out cases,
`--glance`, `echo.py`, a blind scoring, a review and the latency gate run
on that head.

## What the reviews found

Claude Fable 5.2 reviewed the change and failed it twice; two review bots
commented. What changed after the scored runs:

- **One long window.** A window over 6,000 characters dictated into, with
  no other window, was no longer cut from the top, so "byte for byte what
  it was" held only up to 6,000 characters. It is cut from the top again.
- **The wait.** It ran after the transcript was ready, up to 0.3 s. It is
  now counted from key-up.
- **Which window is dictated into.** When the first read failed, the next
  window read took its place and went out as lines, and a tab that shared
  most of its lines with the first window was added to its page. The
  first window is now fixed at the start, and nothing is added to it.
- **Reads that were lost.** A read with a tenth or less of new lines was
  thrown away (a contact's name in a pane that was empty). A window whose
  title changed more often than every half second was never read. A title
  that only counted unread messages blocked the other tabs of its window.
  A page longer than 12,000 characters was read every 2.5 s without rest.
- **Spellings that were lost.** A window that was left out hid its
  spellings from the windows after it. A name that opens a sentence did
  not count as said. A window in a script other than Latin sent nothing.
- **Echo.** With looked-at windows in the prompt, the writer numbers a
  note itself more often. On numbered notes with two looked-at windows it
  opened with another line's number ("[4] ..." after "[90] ") in 6 of 36
  calls, which the echo guard let through; with one window it opened
  with the field's own number in 4 of 36, which the guard drops. On the
  signed build it wrote the whole line above the cursor once in three
  dictations. The guard now drops both. A first version that dropped
  only a number in the field's own brackets still let 1 of 36 through
  ("9. ..." after "[95] "), so any number written as a marker is dropped
  there. `echo.py` has six such cases: 0 of 18 calls inserted one.
- **The eval.** `--glance` gave main the real windows, so "3 of 72 on
  main" was not a glance figure; it is 1 of 72. A spelling inside a longer
  word counted ("page 2" in "page 20"); no score changed when that was
  fixed.

The second review found four faults in those fixes:

- **A title that spins.** A window whose title changed four times a second
  or more was asked for at every tick and never read, because the title
  had changed again by the screenshot. That included the window dictated
  into. A title that differs from a known one only in a few digits or
  symbols (a spinner's frame, an unread count) is now that title. This
  replaces the rule that left such a window alone after one read.
- **A tab passed through.** Half a second counted from when the window
  came to the front, so the next tab was read at once. It counts from
  when the tab did, again.
- **The window dictated into, under another title.** It became a looked-at
  window of itself, was read eight times in 40 s, and could fill every
  place. Another title of that window now holds only the lines its page
  does not show, and when there is none it is the same window still.
- **Echo.** The guard dropped a line the speaker said again when one word
  was heard differently or another sentence came first, a sentence that
  only began like an earlier line, the "1." of a list the writer numbered
  itself, and "100." for a spoken "One hundred." All stay now. The 117
  saved answers of `echo.py` come out as before: none inserted.

## Fixes after review, 30 November and 1 December

Review findings on the pushed branch, each with a test:

- **Echo guard.** An earlier field line is dropped only when the
  transcript plainly does not have it: a line counts as said when the
  transcript has its longer words in any order and in any sentence (all
  of them for two or three, all but one for four or more), so a sentence
  the writer put in written order, a line of two spoken sentences and two
  sentences joined into one line all stay. A number written in digits is
  not looked for, and spoken number words do not count against the
  reach. `echo.py` counts an earlier line repeated with or without its
  marker.
- **A name hidden by a copy that is not sent.** A line of the window
  dictated into, or of an earlier window looked at, hid the same
  spelling in a later window even when its share then dropped that line,
  so the name was sent nowhere. A spelling is now hidden only by a copy
  the prompt sends.
- **A tab of the window dictated into.** It lost every line the target
  had shown, also lines past what the prompt sends of the target. It now
  loses only the lines within `screenTextLimit` from the target's top.
- **A title that changed only in digits.** The rule that checked such a
  title by what the window shows made a window dictated into whose title
  ticks a looked-at window of itself (22 reads in 60 s on a clock model).
  It was reverted; a test pins 2 reads.

## Two fixes to form J, 3 December

- **An ordinary word got a correction sentence** ("confirmation" paired
  with a window's "Conformation"). A pair by sound now needs a transcript
  run with a word written as a name, a capital that does not open a
  sentence; any other match by sound leaves the dictation unsettled, so
  the names block goes out (64e83e38).
- **Building the prompt was slow.** It runs after the transcript arrives,
  and form J paired every line of every looked-at window: up to 10 s at
  b072e80d, 100 to 150 ms more than the names block alone at f77d9f90.
  Of the three ways out (an early stop proven per transcript word,
  pairing only the lines the prompt keeps, or the names block alone
  measured again on #226's rules), I chose the second: its cost is
  bounded by the 6,000-character limit by construction, it needs no
  per-word proof, and the prompt form stays the measured one. Pairs now
  come from the lines the names block would send; one `SpokenWords`
  serves the names block, the pairs and the unsettled check, and
  `unsettled` searches by bytes instead of NSString `range(of:)`
  (b75040b2, on top of a2265f9a).

Optimized promptdump in a Linux orb, process start included, median of
15 interleaved runs, 4 captures of 12,000 characters (this machine is
about twice as slow as the M2 Mac mini; the bar is the names block alone
plus 30 ms, and under 300 ms for the third row):

| Input | Names block only (095db22d) | f77d9f90 | b75040b2 |
| --- | --- | --- | --- |
| Real eval page text | 235 ms | 318 ms | 174 ms |
| Identifiers and paths | 50 ms | 146 ms | 51 ms |
| Long runs of capitalized words | 145 ms | 291 ms | 286 ms |
| Largest eval case (`long_sheet_sku`) | 29 ms | 74 ms | 54 ms |

Over the 123 `windows.py` prompts (62 cases, 61 with `--glance`) the
median prompt costs 2.6 ms more than the names block alone (b072e80d:
116 ms), the worst 42 ms (`held2_long_candidates`). The prompts differ
from b072e80d only in `narrated_chat_incident` (the first fix) and
`glance_held2_app_tax_ack`, where f77d9f90 paired "Parithi
Ganasamurthy" with a glanced music player's "Paper Lanterns Mira"; a
window the names block leaves out now pairs nothing. One-window prompts
are byte for byte main's (300 of 300, 154 over 6,000 characters), and
so are the 77 `fidelity_cases.json` prompts.

Model runs on d8188167 (main merged in), GPT-6 Luna:

| Run | Result | Bar |
| --- | --- | --- |
| Narrated, 6 rounds, twice | 100.0 and 100.0; 0 of 54 leave a sentence out, both | at most 1 of 54, mean 90 |
| 25 older cases, 3 rounds | 99.5; 0 of 75 | 97.0, at most 2 of 75 |
| Held out, 3 rounds | 92.6; 1 of 84 | 89.0 |
| Older cases with `--glance` | 2 of 72 leave a sentence out | at most 2 of 72 |
| `echo.py`, 3 rounds | 5 of 117 echoes from the writer, 0 inserted | 0 inserted |

Blind scoring by Gemini 4 Neon through agy (one task, 213 texts from the
narrated, older and held-out runs, shuffled, keys opaque): mean 95.8
(narrated 96.2, older 97.6, held out 93.9), lowest 68.

Neon's review of d8188167 scored 76 with one High and four Medium
findings, all reproduced and fixed with tests:

- **High: a looked-at window in another script was left out.** Pairs and
  `unsettled` read Latin letters only, so a Tamil or Chinese window the
  names block kept settled nothing and was dropped. Such a window now
  sends the names block.
- **A name that also opens a sentence lost its pair.** `heard(name:)`
  kept the first run at the best distance, the one opening a sentence, and
  marked the dictation unsure. A run written as a name now wins over an
  equally near one that is not.
- **An identifier read near what was said was dropped** ("RF0417" for
  RF-60417). Since pairs come from the lines the names block sends, a
  window whose only said item is such an identifier sent nothing; it now
  counts as saying something (`heard(near:)`), so one candidate pairs and
  two go out in the names block. The old test of two candidates passed
  without reaching the pairing.
- **A word with capitals inside** ("VoiceiQ", "McKinsey") that the
  transcript writes as "Voiceiq" counted as said and settled, so it went
  out nowhere. It now counts only with the same capitals.
- **`windows.py` reach and screen characters left out the pair
  sentences.**

None of these changes any of the 123 `windows.py` prompts, so the model
runs and scores above stand. Timing: long capitalized runs 294 ms (bar
300), the median eval prompt +2.7 ms over the names block alone.

Neon's second review (afe7bf6a) scored 86: the High and three Mediums
resolved, the fourth only in part. A heading with such a word ("VoiceiQ
Release Notes") made a false pair of the whole heading, and a short brand
that opens a sentence ("Voiceiq is ready.") or is written in lowercase
still went out nowhere. Now a word with capitals inside pairs by its
letters on its own, also at a sentence's start, and a longer run around it
is left alone; the lowercase check reads ASCII bytes, so an "İ" elsewhere
on screen no longer switches it off. A Codex review found building
`SpokenWords` quadratic in the transcript's length (7.8 s for 9,000
words); it is linear now (0.7 s), and a dictation with no window read
builds none. The 123 prompts are still unchanged; long capitalized runs
take 295 ms.

Neon's Low findings stay open: codes of four or five letters and digits
("ENG-42") are not indexed for pairing; a lone dash in the transcript can
start a run; "Dr." and "Mr." open a sentence, so a name after them goes
out in the names block instead of a pair; a tab of the window dictated
into can be merged with another through shared chrome; and three small
ValidationGate and `screenPairs` edge cases.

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
  of the 97 prompts behind the scores above.
- A looked-at window whose only said name the speech model mangled past
  its sound ("Tagh Omerchu" for Tadhg Ó Murchú) counts as unrelated and is
  left out.
- A long number with no letter in it (an account or acknowledgement
  number) and an address that starts with its number are not sent from a
  looked-at window. The second held-out batch has one of each.
- A window that stays in front is read again on a schedule, and a re-read
  in progress at key-up is stopped. A scroll in the last two seconds
  before key-up can be missed.
- A tab beside the window dictated into is a lookup, and holds the lines
  that window does not show. The window itself under a title that changed
  in words, with text that changed too, is taken for such a tab.
- Two pages of one window whose titles differ only in a few digits
  ("Invoice 77231", "Invoice 77232") share a page and its place in the
  prompt. When the window dictated into is one of them ("Notes
  2026-11-29" dictated into, "Notes 2026-11-22" looked at), the other is
  not read: a lookup is read again half a second after such a title
  change, the window dictated into is not. A rule that read the window
  dictated into too was tried and taken out. A window dictated into whose
  title ticks ("agent — 12s") and whose text streams then became a
  looked-at window of itself once the speaker had been to another window
  and come back: on a clock model it was read 22 times in 60 s and a
  121-line second page of it was kept, against 4 reads and no second
  page without the rule.
- A title bar read as a line ("Untitled — Edited") leaves a one-line page
  for that window and puts it on a lookup's re-read schedule: 7 reads in
  40 s on the clock model.
- A page of one window turned to for under half a second can be read
  when its title differs from the last one only in digits and a repeat
  read of that window is due.
- A long page in a script other than Latin, over its share, is cut from
  the top: its lines are not scored by what was said.
- A window whose title changes in words more than twice a second is not
  read.
- A view longer than 12,000 characters is held as its newest lines, so
  reading it again can drop its top.
- In a script other than Latin a window is sent when it shows any word
  that was said, and a name inside a line of Chinese is not found.
- A word of six letters or more that opens a sentence can bring in a
  window that shows a name it sounds like ("Finally" beside "Finley").
- The eval has no case with two tabs that share most of their lines, no
  window over 6,000 characters dictated into, and no page in a script
  other than Latin. `ScreenReadsTests` covers those rules, not a model.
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
- The wait for a read in progress ends 0.7 s after key-up. With a
  transcript that arrives sooner, a dictation can wait up to the
  difference: about a tenth of a second for the 0.6 s the speech service
  takes, more for a faster one.
- In a script other than Latin, every word of a looked-at window is sent,
  not only names.
