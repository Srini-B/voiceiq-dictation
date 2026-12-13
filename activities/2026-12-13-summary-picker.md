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

Neon scored b40eda98 93 and closed the upgrade finding. Its remaining Low
concerned a fresh Mac that finished onboarding before the first download.
On relaunch, an empty sync record now leaves the unset preference absent
so it can still take another Mac's original Short choice.
