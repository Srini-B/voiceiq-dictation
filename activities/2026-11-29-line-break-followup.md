# 2026-11-29: Line-break decision, review follow-up

Fixes from a Claude Fable 5.2 review of the line-break decision
(`activities/2026-11-29-line-break-decision.md`, pull request #215).

## Web chats were never recognised (High)

`FieldKind.inApp` took the page's host with `URL(string:)`. The Mac hands it
the page as `BrowserPageURL.displayForm` makes it: host and path with no
scheme, such as `app.slack.com/client/T0`. A string like that has no host
to `URL`, so no entry of `chatPages` ever matched. A text area on a chat's
page (Slack, Discord, WhatsApp Web, ChatGPT, Claude) counted as a document,
where a greeting or a finished line may be followed by the blank line the
writing model asked for.

`inApp` now adds `https://` to a page that does not start with `http://` or
`https://`. A `://` further in is part of the path
(`www.perplexity.ai/search/what-is-https://example.com`): `displayForm`
never writes a scheme.

The line-break eval did not catch this: each case states its field kind, so
the eval never ran `inApp`. `FieldKindTests` now does, with the page that
`BrowserPageURL.displayForm` returns.

## A chat keeps the layout's own line breaks (Medium)

Since #215 a chat got no line break before the dictation at all, so
"- Eggs" after "- Milk" joined its line in Slack, Teams and ChatGPT, where
the app before #215 put it on the next line. With the fix above, every web chat would
have lost those breaks too.

- Mac: `FieldLayout.leadingGap` drops the layout's own break only in a
  one-line field, a code editor and a terminal. A chat keeps it, as a
  field of unknown kind does. A line break that is pasted or typed
  (`TypingInserter` types it as Shift-Return) does not send. A chat still
  never gets the new line or paragraph the writing model asked for.
- iPhone: a line break the keyboard types does what the return key does, so
  a Send key now counts with the other submitting return keys
  (`KeyboardModel.fieldKind` returns `.singleLine`: no break at all, as
  before). A chat app's field with a line break before the cursor is
  unknown instead of a chat, so it keeps the layout's own breaks, as
  before #215: "- Bread" after "- Milk\n- Eggs" goes on the next line.

`linebreak_cases.json`: `teams_list_like` now also accepts "new paragraph".
When the writer turns the spoken "First, … Second, …" into a two-line list,
the list goes in after a blank line, as before #215, which started it on the
"Agenda for tomorrow:" line with item 2 below. The case's real fault is the
writer making a list in a chat, which the first entry already records.
The edit has a cost: after that lead-in a chat can only start on the same
line or after a blank line, and both are now accepted, so this case's
placement score can no longer flag the writer making the list. The 0 wrong
breaks below count the case with its new accept list; by the old one the
same-replies row has 1 and the new run 3.

## Copy in the Live Activity kept the line breaks (Low)

`AppModel.copyWaitingResult` put the waiting result on the clipboard with
the line breaks that ask for a start. A paste cannot read the field, so the
copy now drops them (`LineStart.dropped`), as `copyIfNotTyped` already did.

## Checks

- Linux Swift against the package's `VoiceIQBridge` sources, before and
  after: the scheme-less Slack page read as a document, now a chat; in a
  chat, "- Eggs" after "- Milk", "2. …" after "1. …" and a sentence after a
  heading ran on, now each starts its line; a code editor and a one-line
  field still get no break.
- `eval/dictation/linebreak.py`, 57 cases × 3 on GPT-6 Luna. The same 171
  replies fitted by #215's build and by this one differ in one insert, the
  `teams_list_like` list above.

| Build | Placement | Wrong breaks | Missing breaks |
|---|---|---|---|
| #215 with the host fix alone | 98.8 | 0 | 5 |
| this change, same replies | 98.8 | 0 | 5 |
| this change, new run | 98.6 | 0 | 6 |


  In the new run the writer made the `teams_list_like` list in all three
  rounds, and each went in after a blank line. The missing breaks are
  `note_title_body` and `note_after_colon`, three rounds each, as before.
- CI: package tests, Mac build, iPhone build.

Not checked: a signed build in a browser on a Mac. Which Accessibility role
each web chat's composer reports was not read live; one that is not a text
area stays unknown, with the layout's own breaks only.

## Second pull request: more hosts, and three smaller fixes

- **Chats that are part of a site.** A `chatPages` entry may carry a path
  and then matches only that path and what is under it. New:
  `facebook.com/messages`, `linkedin.com/messaging`, `instagram.com/direct`,
  `x.com/messages`, `x.com/i/chat`, `mail.google.com/chat`,
  `teams.cloud.microsoft` and `ampcode.com`. X's post composer stays a
  document, where a spoken "new paragraph" works. Slack and Discord still
  match by host: narrowing them to `/client` and `/channels` was tried and
  taken back, because a page captured without its path (an address bar
  that shows only the host) would have stopped being a chat, and nobody
  has read what a live browser reports.
- **Code editors.** VS Code Insiders, VSCodium and Sublime Text 3, by bundle
  ID. No chat app was added: the new chats are web pages.
- **The mid-sentence stop guard** (`ValidationGate.continuingSentence`) no
  longer fires after "to", "that" and "will", which can end a sentence:
  "I agree with that" + ". Let's move on." keeps its full stop. The prompt
  still names those words to the writer.
- **"Good" opens a greeting** only before morning, afternoon, evening or
  day (`FieldLayout.greets`): "Good news," is not followed by a new
  paragraph.
- A stale comment on `AssemblyAIClient.write` named a `"start"` field the
  answer does not have.
- A page's scheme is read in any case (`HTTPS://`). No caller passes one.

Checks:

- Linux Swift against the package's sources, in a scratch harness that is
  not in the repository: 53 assertions on the layout breaks, the page
  and editor matches, the stop guard and the greeting, 20 of which fail
  on main after the first pull request. The tests in `FieldKindTests` and
  `ValidationGateTests` carry the ones that matter.
- `eval/dictation/linebreak.py`, 57 cases × 3, a new run on this build:
  placement 98.2, 1 wrong break, 7 missing. The wrong break is
  `doc_after_list_paragraph`, round 1: the writer put "- " before "Let me
  know if I missed anything." after a two-item list, so it went in as a
  third item on the next line where a blank line was wanted. The extra
  missing break is `doc_address_line`, round 1, where the writer asked for
  no break. Neither comes from this change. The prompt is the same, byte
  for byte, on main and on this build for all 57 cases, and the run's 171
  replies fitted by main's build give the same 171 inserts and the same
  score. The first pull request's 171 replies fitted by this build also
  give the same inserts (98.6, 0 wrong, 6 missing). The writer did this in
  1 of the day's 12 calls for that case, across four runs; the other three
  runs had no wrong break. The eval cannot show a gain or a loss from this
  pull request either: no case's field ends in "to", "that" or "will" or
  starts with "Good", and each case states its field kind. The runs'
  replies are not in the repository.
- The reviewer (a thread started on Claude Fable 5.2) ran writer calls of
  its own: 14 fields it chose, 5 rounds each, 60 of the 70 calls on fields
  ending in "to", "that" or "will". It is a small sample of chosen
  sentences, not a rate. Of the 30 calls where such a field was a finished
  sentence ("I agree with that", "That's who I sent it to"), 10 came out
  right on this build and none on main: the writer opened with a full
  stop, main dropped it and this build keeps it. In the 30 calls on
  unfinished fields the writer wrote no stop, so the guard did not act on
  either build.

## Known gaps

- `ampcode.com` matches the whole site, so an Amp document or settings
  page counts as a chat and loses the break the writing model asked for.
- The chat windows Facebook and LinkedIn open over a feed page have the
  feed's address and stay documents.
- X's chat may also live on `chat.x.com`, which is matched only under
  `/i/chat` and `/messages`. Not confirmed in a signed-in browser.
- A page captured without its path does not match an entry that has one.
  The window's own address is read first and should carry the path; an
  address bar that shows only the host would not.
- The stop guard still drops a full stop after "with", which can also end
  a sentence ("That's the team I work with" + ". They ship on Fridays.").
  In the reviewer's 35 calls on fields ending in "with", the guard fired
  10 times, each time on a finished sentence, and never on an unfinished
  one, where the writer wrote no stop.
- Found by the reviewer on main, in 0.8.0, and not touched here: the
  writing prompt tells the writer that text ending in "should", "will",
  "to" or "that" stops mid-sentence, and the writer then joins a finished
  sentence to the next one. "I don't want to" + "Ask Meera if she can
  cover." came out as "I don't want to ask Meera if she can cover" in 5 of
  5 calls, which reverses the meaning. No check after the writer can
  repair that; it needs a change to `PromptV1.fieldSection` and its own
  eval run.
- Google Chat's pane inside Gmail differs from mail only by the URL's
  fragment, which the app does not read, so it stays a document.
  `mail.google.com/chat` is a chat.
- Hosts without a path in `chatPages` (`app.slack.com`, `discord.com`,
  `claude.ai`, `chatgpt.com`, `perplexity.ai`) match the whole site and
  its subdomains, so a text area on a Slack canvas, `support.discord.com`
  or a settings or docs page there counts as a chat and loses the break
  the writing model asked for. It keeps the layout's own breaks.
- The page is read when the dictation starts; a page opened before the
  insert is not seen.
- The iPhone `KeyboardModel.fieldKind` change has no test: CI builds the
  keyboard and does not run `KeyboardTests`. It was checked by reading the
  code and by the reviewer's copy of its logic, not on a device.
- With Press Return after paste on for every app, a text area in an editor
  or terminal outside `codeApps` counts as a chat and gets the layout's own
  breaks, as before #215. Whether any such app shows its text to
  Accessibility was not confirmed.
