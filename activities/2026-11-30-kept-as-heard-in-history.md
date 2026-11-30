# 2026-11-30: History records dictations kept as heard; iPhone says so

## Why

The owner asked why some dictations are "pasted as heard". When the swap
from the draft (the transcript as heard) to the written text did not land,
the transcript stayed in the field, but nothing recorded it afterwards:

- Mac: the pill said "Kept as heard. Paste last has the written text", and
  History saved the row as `inserted` with the written text, as if that
  text had gone in.
- iPhone: the keyboard kept the draft (the field changed, the keyboard
  moved or was dismissed, a key was typed, Start was tapped, or no written
  text came within 60 s). The user saw no message, and the app always
  reported success, so History showed nothing either.

## What changed

- `SessionMeta.keptDraft` (`KeptDraft`: the reason in a few words, and the
  transcript left in the field) and the History row's `keptDraft` column
  (migration `v6-keptDraft`). The status stays `inserted` and the row's
  text stays the written text, so Copy and Paste last still have it.
- Mac: `TextDraft.keptReason`. `FieldDraft` names each refusal, and
  `completeTranscription` saves it for a refused swap and for `.lost` and
  `.unseen` drafts.
- iPhone: the keyboard strip says "Kept as heard. Paste last has it
  written" (or "Kept as heard. It's in History" before the written text
  has come). It reports the draft in `SharedStore.keptDrafts`, and the app
  marks that dictation's row (`DictationCoordinator.recordKeptDraft`, or
  `HistoryStore.markKept` after the job ended).
- History: a "Kept as heard" chip and the reason as the status on the
  Mac, and a "Kept as heard" detail row on iPhone.
- Not synced: iCloud records keep text and status only. Marking a row kept
  changes neither, so it is not uploaded again, and older builds ignore
  the column.

## Tests added (not yet run)

VoiceIQCore tests in `DraftInsertTests` and `HistoryStoreTests`: a refused
swap saves a row marked kept with the reason; an unseen paste saves
"kept" with no transcript claimed in the field; a later iPhone report marks
a saved row and its meta.json while keeping its iCloud state; a meta.json
from an older build still reads. After the first review: a `.lost` draft
is saved as kept with its reason; a swap after which the field changed
otherwise records no transcript as left in the field ("Couldn't see the
text land" in History); and a mark an iPhone keyboard reports while the
job runs survives the job's last save. The orb has no Swift toolchain, so
CI is the first to compile and run these. The keyboard note and the
iPhone report were not run on a device or in the Simulator.

## Not covered

- After the app restarts, the app no longer knows which dictation offered
  a draft, so a report that arrives then is ignored.
- A draft a keyboard process left marked when iOS ended it
  (`settleLeftDraft`) is not reported, because the new process does not
  know which dictation it was.
