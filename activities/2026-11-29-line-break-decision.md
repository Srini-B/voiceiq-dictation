# 2026-11-29: A dictation can start on a new line or paragraph

## Why

cyron asked whether VoiceiQ can tell when dictated text should go on a new
line instead of continuing the line before the cursor. Before this change,
Mac and iPhone shared one rule (`SurroundingText.fitted` →
`FieldLayout.leadingGap`), which broke the line only for structure: a list
item after a list, a quote or table row, text after a heading, prose after a
finished list, and a multi-paragraph mail after a greeting. Prose after prose
always went on the same line, and a line break the writing model put at the
very start (a spoken "new paragraph") was trimmed before insertion.

## What changed

- The writing model opens its text with one line break for a new line or two
  for a new paragraph (`PromptV1.fieldSection`), in the same call. The answer
  schema stays `{"text"}`: a second `"start"` field was tried first, and with
  it GPT-6 Luna kept writing after the JSON object in 13 of 76 D-set calls
  (once up to the 4,000-token cap, 32.7 s), against 1 to 2 in 76 with one
  field. A prompt hint about titles was also tried and dropped: it made the
  writer end "I think we should" with ". Push" and turn a chat's "First, …
  Second, …" into a list.
- `PromptV1.dictationAnswer` reads the opening breaks as a `LineStart`
  (`VoiceIQBridge`) and returns the text without them.
- `ValidationGate.checkedStart` settles the start: a spoken "new line" or
  "new paragraph" opening the transcript decides it; then the field's shape
  (`FieldLayout.expectedStart`): the body after a greeting that opens the
  field, a sign-off after a body, the name under a sign-off line, the next
  short entry of a list without markers; unless the user's writing rules
  speak of layout (`EmailLayout.rulesDecideLayout`). After a finished
  sentence a break the writer asked for stays only for a sign-off, the next
  labelled line ("Wednesday: …") or a marked subject change ("Separately, …").
- `ValidationGate.restoringListNumber` puts back the number of a list's next
  item that the writer left out ("Three, rent a car" after item 2), and
  `ValidationGate.continuingSentence` drops a sentence end the writer put
  after "should", "to", "the" and the other words the prompt names.
- `TranscriptionResult.lineStart` travels to the insert as the line breaks
  `TranscriptionResult.inserted` starts with. History and Paste last keep the
  text alone; an insert that cannot read the field drops the breaks.
- `SurroundingText.kind` (`FieldKind`) says what a line break does in the
  field. Mac (`AXInserter.fieldKind`): `AXTextArea` is a document unless the
  app is a chat, terminal or code editor, or Press Return after paste
  applies; `AXTextField`, `AXSearchField` and `AXComboBox` are one line;
  other roles are unknown. iPhone (`KeyboardModel.fieldKind`): a return key
  that submits, or a field that is not prose, is one line; a Send key or a
  chat app is a chat; text before the cursor holding a line break proves a
  document; otherwise unknown.
- `FieldLayout.startGap` makes a requested break only in a document, where
  the cursor ends a line of prose with nothing after it, the text does not
  start lowercase, and the line is a finished sentence, a lead-in ending in
  `:`, a greeting, a sign-off line, a title or a list entry; never after a
  comment line. One-line fields, chats, code editors and terminals get no
  leading line break at all; unknown fields keep the old layout breaks only.
- Draft swap: the raw draft goes in on the same line (marked text never holds
  a line break); the written text that replaces it carries the break.

## Checks

`eval/dictation/linebreak.py`: 57 cases (mail, notes, docs, lists, chat,
code, one-line fields), 3 rounds on GPT-6 Luna at effort none, through the
app's own prompt, parsing, checks and fitting (`eval/promptdump`, "reply"
mode).

| Build | Placement | Wrong breaks | Missing breaks | Writer p50 / p90 |
|---|---|---|---|---|
| main (55 cases) | 91.3 | 0 | 36 | 1.58 s / 4.75 s |
| final (57 cases) | 98.6 | 0 | 6 | 1.55 s / 1.63 s |

Claude Fable 5.2, in its own thread, judged the field text after each insert:
90.4 over 171 runs. Its lowest: teams_list_like (15 to 22), where the writer
turned a spoken "First, … Second, …" into a two-line list inside a Teams chat
(the line break is inside the text, not before it; main's writer did not do
this in 3 runs), and note_title_body (40 to 68), where the body ran on after
the title "Vendor call".

D-set on the same STT-3.7 transcripts, 2 rounds, main / final: D1 94.7 /
96.8, D2 96.5 / 97.3, D5 100 / 100, writer p90 1.80 s / 1.75 s, end-to-end p90
2.53 s / 2.52 s, replies with text after the JSON 2 of 38 (one round) / 1
of 76. Fable judged D4 92.3 on the final build; D3 57.8, with every
Tamil-English case and Hinglish failing on both builds (main D3 and D4 overall
78.3, final 78.8).

Review findings (Codex) fixed in the PR: a sentence starting "Best" or
"Love" read as a sign-off; a short line before a capitalised name read as a
title; layout rules in the user's writing rules were bypassed; a number the
writer kept as a word was doubled; the mid-sentence stop guard fired after
words that can end a sentence and lowercased names.

Not checked: a signed build on the Mac mini or the Simulator. The Mac field
kinds come from Accessibility roles that were not read live here; a web
editor that reports another role (Gmail in Chrome may) is unknown and keeps
the old behaviour. On iPhone a mail body whose text before the cursor has no
line break is unknown, so "Hi Priya," + body stays on one line there. Line
breaks inside a written text going into a chat (a spoken list) are unchanged
from main.
