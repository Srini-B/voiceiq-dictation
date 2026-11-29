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
  (once up to the 4,000-token cap, 32.7 s), against about 1 in 38 with one
  field.
- `PromptV1.dictationAnswer` reads the opening breaks as a `LineStart`
  (`VoiceIQBridge`). `ValidationGate.checkedStart` holds it to what was said:
  a spoken "new line"/"new paragraph" opening the transcript decides it;
  after a finished sentence a break stays only for a sign-off, the next
  labelled line ("Wednesday: …"), or a subject change the speaker marks
  ("Separately, …").
- `ValidationGate.restoringListNumber` puts back the number of a list's next
  item that the writer left out ("Three, rent a car" after item 2).
- `TranscriptionResult.lineStart` travels to the insert as the line breaks
  `TranscriptionResult.inserted` starts with. History and Paste last keep the
  text alone; an insert that cannot read the field drops the breaks.
- `SurroundingText.kind` (`FieldKind`) says what a line break does in the
  field. Mac: `AXTextArea` is a document unless the app is a chat, terminal
  or code editor, or Press Return after paste applies; `AXTextField`,
  `AXSearchField` and `AXComboBox` are one line; other roles are unknown.
  iPhone: a return key that submits, or a field that is not prose, is one
  line; a Send key or a chat app is a chat; text before the cursor holding a
  line break proves a document; otherwise unknown.
- `FieldLayout.startGap` decides in a document: the body after a greeting
  that opens the field, a sign-off after the body, and the name under a
  sign-off line go on their own line or paragraph whatever the model asked;
  a break the model asked for goes in after a finished sentence, a lead-in
  ending in `:`, a title or an entry of a list without markers. Never
  mid-sentence, mid-line, before lowercase text, or after a comment line.
  One-line fields, chats, code editors and terminals get no leading line
  break at all; unknown fields keep the old layout breaks only.
- Draft swap: the raw draft goes in on the same line (marked text never holds
  a line break); the written text that replaces it carries the break.

## Checks

`eval/dictation/linebreak.py`: 55 cases (mail, notes, docs, lists, chat,
code, one-line fields), 3 rounds on GPT-6 Luna at effort none through the app's own
prompt, parsing and fitting (`eval/promptdump`, "reply" mode).

| Build | Placement | Wrong breaks | Missing breaks | Writer p50 / p90 |
|---|---|---|---|---|
| main | 91.3 | 0 | 36 | 1.58 s / 4.75 s |
| final | 98.8 | 0 | 5 | 1.53 s / 1.63 s |

Fable 5.2 judged the field text after each insert (its own thread, rubric in
the PR). D-set on the same STT-3.7 transcripts, 2 rounds: D1 94.7 main / 94.7
branch, D2 96.5 / 96.8, D5 100 / 100, writer p90 1.80 s / 1.76 s.

Not checked: a signed build on the Mac mini or the Simulator. The Mac field
kinds come from Accessibility roles that were not read live here; a web
editor that reports another role (Gmail in Chrome may) is unknown and keeps
the old behaviour. On iPhone a mail body whose text before the cursor has no
line break is unknown, so "Hi Priya," + body stays on one line there.
