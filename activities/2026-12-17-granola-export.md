# 17 December 2026: Export all meetings as Granola CSV

Cyron wanted to move meetings to apps that already read Granola files. Both
Muesli and Wispr Flow accept the CSV directly, so both VoiceiQ apps use the
same eight columns without an archive or extra files. Muesli rejects a whole
batch for one empty record, so meetings without text get a visible placeholder.
See [format and limits](../docs/GRANOLA_IMPORT.md#export-all-meetings).

The round-trip check exports three synthetic meetings, imports the file into
a fresh store, compares saved notes and speaker turns, and plans a repeat import.
No change to existing meeting files or storage schema is required.

Review caught a sync risk: a text copy imported before the recording arrived
on a second device could replace or delete the recording under its original
CloudKit ID. The writer now derives a stable, separate UUID before the file
leaves the device. Even an older reader receives only the copy ID.
