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
main had put it on the next line. With the fix above, every web chat would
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
  unknown instead of a chat, so it keeps the layout's own breaks, as on
  main: "- Bread" after "- Milk\n- Eggs" goes on the next line.

`linebreak_cases.json`: `teams_list_like` now also accepts "new paragraph".
When the writer turns the spoken "First, … Second, …" into a two-line list,
the list goes in after a blank line, as main put it; #215 started it on the
"Agenda for tomorrow:" line with item 2 below. The case's real fault is the
writer making a list in a chat, which the first entry already records.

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

## Known gaps

- `chatPages` matches by host, so a text area elsewhere on a chat's host (a
  Slack canvas, `support.discord.com`) counts as a chat and loses the break
  the writing model asked for. It keeps the layout's own breaks.
- The page is read when the dictation starts; a page opened before the
  insert is not seen.
