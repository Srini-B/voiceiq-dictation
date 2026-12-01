# Mac mini cleanup and clean-up-when-done rule (2026-12-01)

cyron asked to clear the leftover simulators and VoiceiQ checkouts on the Mac mini, outside the work window, and added a standing rule: every thread cleans up after itself as soon as its work is done (AGENTS.md).

What was removed:

- 47 worktrees under `~/Documents/bbe` (`voiceiq-dictation-*`, `vq-*`), plus the non-git scratch folders `vq-demo`, `vq-draft-harness`, `vq-gate-d-out`, `vq-logs` and `.vq-gate-2284c`.
- 13 duplicate iOS 27.0 simulators. One of each device type stays: iPhone 18 Pro, iPhone 17 Pro, iPhone SE (3rd generation), iPad Pro 11-inch (M5), iPad mini (A17 Pro), iPad (A16).
- 6 DerivedData folders for workspaces that no longer exist (about 13 GB).

About 91 GB of disk was freed. Before removal, unsaved work went to `origin` as `backup/cleanup-2026-12-01/{pr167,vq-126,probe-axspeak,vq-tap-probe,scratch-scripts}`. The `Info.plist` edits left in 12 copies were the calendar usage strings already in pushed history (a3b4362d), so they needed no backup.

Kept: `voiceiq-dictation`, `voiceiq-dictation-draft-swap-everywhere` (the iPhone draft-swap thread resumes there), and `voiceiq-dictation-vq-redesign`, whose `.amp/in/tools/vdisplay` virtual display process is still running.
