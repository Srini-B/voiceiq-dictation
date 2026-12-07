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
