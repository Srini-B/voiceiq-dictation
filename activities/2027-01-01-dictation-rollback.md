# January 1: Restore dictation before the fast-speech changes

Cyron reported worse results and reversed the decision to keep the continuous repairs. Restore the shared text path from immediately before #483, including the draft handling from #482. Remove #483, #484, #489, #490's text checks and #491. Keep #490's rich-text paste checks, the Stop and wrong-field protections, TinyASR and language selection.

Restore ordinary Dictionary replacements even when both forms occur (#506) and retire the device-local Writer switch (#508). Ignore saved off values without deleting preferences. An approved Writer can receive text again, including from TinyASR. Mention this in release notes before rollout.

The first pass matched v0.29.1 formatting exactly. Neon (84/100) identified two independent protections to keep: skip the draft swap when no Writer is available and never treat a price or clock time as a list number. Retain the optional Gemini footer handling too. Offline regression cases cover the original prompt, old off setting, local fallback, Smart output and paired names. Revert the rollback as a unit to restore the three features. No data migration is needed.

The Mac mini reproduced both rollback cases on main and matched the pre-#483 results on the first revision. Both Medium findings failed on that revision and passed after the fixes. Neon closed all three findings at 96/100 on the second pass. The subsequent CodeRabbit fixes retain main's automatic language detection for Tidy when a writer fails and limit the Transcription alone note to Gemini cloud dictation.
