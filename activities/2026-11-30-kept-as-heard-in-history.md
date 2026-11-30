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

## Verified

VoiceIQCore tests in `DraftInsertTests` and `HistoryStoreTests`: a refused
swap saves a row marked kept with the reason; an unseen paste saves
"kept" with no transcript claimed in the field; a later iPhone report marks
a saved row and its meta.json while keeping its iCloud state; a meta.json
from an older build still reads. After the first review: a `.lost` draft
is saved as kept with its reason; a swap after which the field changed
otherwise records no transcript as left in the field ("Couldn't see the
text land" in History); and a mark an iPhone keyboard reports while the
job runs survives the job's last save.

At fcbb71e on the Mac mini: `swift test --package-path VoiceIQCore` ran
417 tests with 0 failures, and the unsigned Mac and iOS builds passed. A
Simulator pass in Messages passed both cases: a key typed over the draft
while the writer ran (the strip said so and the History row was marked
kept), and a swap that landed (the row stayed unmarked). Not yet run on a
real iPhone.

The next commit (second review) makes a draft edited or deleted before the
swap record no transcript, and makes the pill say "Couldn't see the text
land" whenever History does; its test extends the changed-field case. The
commit after it makes the iPhone record no transcript when the field was
cleared or changed around the draft, or the keyboard left it
(`KeptDraftReport.draftInField`). The Mac mini passed both at 68f592f: 417
tests, both unsigned builds. In the third review, the iPhone History label
for such a row changed from "Couldn't see the text land" to "Went in as
heard": the keyboard typed it, so only "can't see it now" is true there.

## Not covered

- After the app restarts, the app no longer knows which dictation offered
  a draft, so a report that arrives then is ignored.
- A draft a keyboard process left marked when iOS ended it
  (`settleLeftDraft`) is not reported, because the new process does not
  know which dictation it was.
