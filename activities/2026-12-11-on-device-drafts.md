# On-device dictations show the draft too (2026-12-11)

cyron reported that with Dictation On device (Cohere Transcribe 2), the field got only the final written text, with no draft of the transcript first, unlike the AssemblyAI flow.

Cause: since #130, `DictationCoordinator.finalizeSession` made a draft only when no on-device transcriber ran (`mayDraft = local == nil`), with no recorded reason. The decoded text went straight to `TranscriptionServicing.write` and was pasted once.

Fix: every dictation may draft. `write` takes an `onHeard` hook that `AssemblyAITranscriptionService` calls, with the Dictionary's replacements, just before the writing model runs, so a draft appears only when there is a writer to wait for. With writing Off or no key the text still goes in once, and places where drafts don't work keep pasting the final text directly. The cloud path's non-streamed draft now uses the same hook instead of its own call.

Neon was out of quota (rule of 2026-12-11), so the PR merged on CI and tests; the skipped review is in `neon-deferred-reviews.md`.
