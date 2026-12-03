# Spark Desktop: no draft from the first dictation

**2026-12-03.** cyron's MacBook (VoiceiQ 0.9.0, Spark Desktop 3.33.1, `com.readdle.SparkDesktop`, Electron) ended Spark dictations with "Kept as heard". A read-only copy of his History and debug log (kept privately in the orb, not in the repo) showed the cause: in both of his first two Spark dictations the draft went in by ⌘V and the field grew by exactly the draft's length, but it never read back at the caret ("draft: went in but not as one exact insert"). So the swap couldn't find the draft, and the toast showed. The second misread turned drafts off for Spark until quit, and the next two dictations pasted the written text once, cleanly. There was no typing, no focus change and no refused selection.

#244's place learning (0.10.0) would skip Spark only after two misreads in one run, so every new user would see two toasts first. Spark is now in `MacDraftPlaces.knownApps`, like Slack: no draft there from the first dictation, and no toast. A known app also matches its channel builds by suffix (".appstore", "-setapp"), since the Mac App Store and Setapp IDs couldn't be checked on a real install. Unlike a learned place, it is never retried; revisit it if the Electron caret misread is fixed.

Neon review (agy) at 63cf55a5: 85, one Medium (other channels' bundle IDs) and three Lows (comment, test and docs wording), all fixed in the next commit.

Not reproduced on the Mac mini: Spark Desktop can't reach a compose window without signing in to a mail account, and no account was used. It was installed, probed up to its welcome screen, and removed with its data and keychain items.
