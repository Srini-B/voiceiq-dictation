# January 1, 2027: Keep dictation text in its field

Cyron asked to remove the second Mac pill and iPhone suggestion-bar copies, including fallback results. Removed the preview callbacks, completion messages and background replacement flash. The main pill, field edits, delivery warnings, Undo, Backspace preview and History remain independent of those displays.

On lobsters-mac-mini, the Release build and 27 core draft tests passed. Isolated Mac HUD renders showed one main indicator while writing and after success. No signed app was launched. The iOS build and 72 keyboard draft and delivery tests passed. On an iPhone 17 Pro simulator running iOS 27, FieldZoo showed the draft and replacement only in the field. When the writer never answered, the warning fit on two lines and suggestions resumed. The host still drew a blue underline in the field despite reporting no marked range. No Safari checks ran.

Neon passed the initial change at 92/100 with four Low findings. Shortened unseen delivery warnings, queued Mac draft warnings ahead of other background notices, skipped the underline delay when no draft landed and used the keyboard's warning color for delivery problems.

No release or data migration. Revert this change to restore the secondary displays.
