# 2026-12-13 · Keep the summary picker current

Neon's meetings review found that an open picker kept its initial selection.
The picker now reads the stored preference directly. Only user edits call
the setter, so a synced reset doesn't write Detailed back as an explicit choice.
The Mac sync list now includes summary length alongside the meeting owner.
