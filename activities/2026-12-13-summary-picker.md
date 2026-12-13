# 2026-12-13 · Keep the summary picker current

Neon's meetings review found that an open picker kept its initial selection.
The picker now reads the stored preference directly. Only user edits call
the setter, so a synced reset doesn't write Detailed back as an explicit choice.
The Mac sync list now includes summary length alongside the meeting owner.

Neon scored c8a2448b 78. The picker finding closed, but an upgrading Mac
could timestamp an old Detailed preference as a new edit. At launch, an
unrecorded preference that used to be local now gets the oldest timestamp.
A pending edit keeps its timestamp. The two-Mac test delays the download
and checks that Short survives, then that a later edit reaches the first Mac.
