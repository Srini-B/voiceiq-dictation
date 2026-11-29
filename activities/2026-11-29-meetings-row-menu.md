# 2026-11-29 — Meetings row ⋯ menu

The M6 rescore found the Mac Meetings row ⋯ menu held only the Folders
toggles and New Folder…, unlike History's and the Dictionary's. It now leads
with the meeting's own actions, a subset of the detail header's More menu
(no Redo transcript and notes):
Rename…, Redo notes (Retry for a failed meeting), the Folders section, then
Delete…, which asks first and names the meeting, since the detail pane may
show another one. Retry is disabled for a discarded recording whose files
stayed behind, as on its banner. A done meeting with no transcript still
shows Redo notes, which then does nothing; the row can't know without
loading the transcript. Rename and Delete act on the row's meeting, not
the selection, through `dialogID`; the header's More menu sets the same
target for the selected meeting. Rename, Delete and Redo notes are disabled
while the meeting records or processes, as the header's More menu is: the
engine's later saves of that meeting would drop a title set meanwhile.

Verification: CI, and Mac captures of the menu on a row that isn't selected,
with the Rename and Delete dialogs.
