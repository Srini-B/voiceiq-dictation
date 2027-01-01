# January 1: Restore dictation before the fast-speech changes

Cyron reported worse results and reversed the decision to keep the continuous repairs. Restore the shared text path from immediately before #483, including the draft handling from #482. Remove #483, #484, #489, #490's text checks and #491. Keep #490's rich-text paste checks, the Stop and wrong-field protections, TinyASR and language selection.

Restore ordinary Dictionary replacements even when both forms occur (#506) and retire the device-local Writer switch (#508). Ignore saved off values without deleting preferences. An approved Writer can receive text again, including from TinyASR. Mention this in release notes before rollout.

The formatting sources match v0.29.1 exactly. Against #482 the only remaining transcription service differences are TinyASR routing and warm-up. Offline regression cases cover the original prompt, old off setting, local fallback, Smart output and paired names. Revert this change as a unit to restore the three features. No data migration is needed.
