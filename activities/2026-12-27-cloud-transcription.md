# 2026-12-27: Retire local speech transcription

Cyron chose to remove offline transcription on Mac and iPhone, keeping speaker identification. Meetings already used provider transcripts; the isolated Mac helper and iOS still need FluidAudio to identify voices. Removed the unused meeting recognizer along with the dictation engines, manifests, warm-up job and transcribe.cpp dependency.

The old no-key default and synced choices make a saved provider or key insufficient evidence of permission. Both apps require fresh per-provider approval on this device, including pending audio. No automatic grandfathering. Launch removes only known transcription downloads. Shared prepared caches cannot be split safely and are left alone.

Regression coverage includes upgrade consent, both providers without keys, retired settings, cache boundaries and speaker download retries. Before release check both apps with synthetic data and update Beta Review instructions. Do not roll back to a build that can retry with the legacy consent policy without first addressing that risk.
