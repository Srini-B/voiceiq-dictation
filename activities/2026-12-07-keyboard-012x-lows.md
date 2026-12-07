# Keyboard: two Lows from the 0.12.0 final check

2026-12-07, after 0.12.0 (98).

## Why

- The copied-text offer's label read "Add copied t…to Dictionary" on the
  iPhone 18 Pro Simulator: the label was cut in the middle to fit.
- One kept draft gave two kept-draft reports: the keyboard that held it
  said "the keyboard was dismissed", in the field; the keyboard that came
  back to the field 12 s later and got the written text said "the
  keyboard left its field", not in the field. The app records only the
  first report it reads for a draft (`KeyboardInserter.takeOfferedDraft`),
  so History showed the first, right one; the shared store still held
  both.

## What changed

- The chip shows the whole label where it fits and "Add to Dictionary"
  where it doesn't (`ViewThatFits`), never a cut label.
- `SharedStore.reportKeptDrafts` keeps one report per draft, the first:
  only the keyboard that held the draft read its field.

## Verification

Mac mini, c25d3bd6: KeyboardTests 105/0; VoiceIQCore 608/0, 1 skipped
(needs the US layout). The chip reads "Add to Dictionary" in full on the
iPhone SE (3rd generation, 375 pt, the narrowest the iOS 27 runtime
offers) and on the iPhone 18 Pro (402 pt): the long label fits neither,
so iPhones get the short one; it stays for wider keyboards. The release
check's Reminders run (writer 6 s, globe at 3.9 s, back 12.7 s later)
leaves one kept report, "the keyboard was dismissed", in the field, and
the transcript in the field. In the release check's own evidence the app
had recorded the first report, so History was right before this change.
