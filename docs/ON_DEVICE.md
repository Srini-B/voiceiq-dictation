# On-device speaker identification

AssemblyAI or Gemini transcribes audio. VoiceiQ still tells speakers apart on the device. Keyboard suggestions and screen text recognition also run locally and do not transcribe recordings.

## Settings

Add or approve a key in Settings → Advanced on Mac or Settings → Provider keys on iPhone and iPad. Choose the provider and Standard or Live under Dictation. Standard sends the recording after you stop. Live can send audio as you speak and retry the full recording if the stream fails.

If Keychain saves the key but not your approval, uploads to that provider stay blocked. Retry with **Allow uploads** on Mac or **Review and use** on iPhone or iPad. You don’t need to paste the saved key again.

Mac setup distinguishes a failed key save from a blocked approval. If AssemblyAI is unreachable, setup reports an unverified key only after both saves succeed. On iPhone, History points to Settings › Provider keys when a dictation needs approval or the provider rejects the key.

## No key

Transcription needs an approved key. The iPhone keyboard opens VoiceiQ for setup before recording. Notes and meetings can still be recorded. If a dictation reaches transcription without an approved key, VoiceiQ saves it in History as `queuedForRetry` with reason `approval`. Approval lets pending audio retry automatically with a connection. Recovered text goes to History, not the active text field. A provider rejecting a submitted key is a different failure (`auth`) and does not put a fresh dictation in the automatic queue.

On upgrade, everyone must approve each provider again on each device. An old installation could have used local speech even with no saved source. `KeychainStore.loadAPIKey(for:)` requires a new device-only marker. Neither key sync, old consent, a provider change nor a legacy source preference grants it. Older versions on other devices keep their own settings.

## Meetings

The first meeting that needs speaker separation downloads pyannote community-1 from Hugging Face (21.6 MB, pinned in `SpeakerDiarizerManifest`). iOS asks before using cellular data. The Mac runs `LocalMeetingJob` in a helper and iOS runs it in process. Both return speaker intervals and voice embeddings. VoiceiQ matches the intervals with the provider’s words. [Voiceprints](MEETINGS.md#names-from-voices) stay with the meeting and sync with it through iCloud.

Deleting the speaker model in Settings removes the download, not the meeting or its voiceprints. Upgrade cleanup removes only the named obsolete speech model directories under VoiceiQ’s `Models` folder. It leaves unknown folders, recordings, text, speaker models and shared Core ML caches alone.
