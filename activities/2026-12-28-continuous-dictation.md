# 2026-12-28: Continuous dictation (#483)

Fast speech is the usual case. Changing the pause timer would miss false stops inside a turn. We kept capture, provider settings, draft timing and the raw history field unchanged. The shared text path repairs narrow English patterns and checks writer output locally. A failure uses the existing fallback rather than spending another request or guessing a missing word.

Offline controls pair run-ons and false stops with paced text, then inject changed conditions, negations, questions and amounts. Review caught a false rejection of equivalent money formats, so the guard reuses the existing number parser. No live accuracy claim or personal recordings. Revert the PR to restore prior behavior; no stored data changes.
