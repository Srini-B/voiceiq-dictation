# On-device dictation and meetings

## TinyASR dictation

In Settings → Dictation, turn on **Use TinyASR for dictation**, choose a language pack and download it. The iPhone keyboard uses the containing app's selection and microphone. It does not load the model in the keyboard extension.

**Auto-detect** is the default when you enable TinyASR or change packs. It picks one language per recording from all installed packs. For example, with English/Russian/Ukrainian and French/German downloaded, you can dictate in English while French/German is selected. Keep the selected pack installed. If more than one pack covers the same language, VoiceiQ prefers the selected one. A retry checks the packs installed at retry time.

Under **Spoken language**, choose **Detect within pack** to narrow the choices, or select a language, dialect or script from that pack to skip detection. Short clips can be misidentified. TinyLID picks the closest available language even for unsupported speech. It cannot hear a preferred writing system, so automatic mode uses the first matching variant. Live detection uses the first four seconds or the shorter clip. Recorded detection uses up to 30 seconds, starting at the first active region for meetings.

Leave **Transcribe as I speak** off for a full-context pass after you stop. Turn it on to process speech as it arrives, including [Mac stop phrases](STOP_PHRASE.md). TinyASR revises open turns at pauses. VoiceiQ uses partial text as evidence of speech and inserts the final result. A failed or empty stream retries the recording locally. To remove a pack, select it and use the trash button. This removes its detection and formatting files too. Turn off TinyASR to use cloud transcription for new recordings. A recording started with TinyASR stays on that route for History retries and crash recovery, even after switching providers. Reinstall its pack to retry.

**Writer still runs online** with the approved provider, even if the cloud Gemini mode is transcription alone. It receives text and context as described in [Privacy](PRIVACY.md). With no key or when Writer fails, the usual Tidy and Dictionary rules apply. TinyASR does not supply an offline Writer. Notes and chat still need a provider. iCloud sync is independent of transcription.

### Runtime and downloads

The [model card](https://huggingface.co/TelegramMessenger/TinyASR) advertises 75 languages. VoiceiQ uses all 38 INT4 packs in the [native runtime snapshot](https://github.com/dkaraush/tinyasr/tree/c2e03f26442ab2e4b9e14c3919a85eede2f86d84). Its 94 distinct codes include script and dialect choices. Each download includes Silero VAD, TinyLID and TinyPar. The app verifies sizes and SHA-256 before publishing each pack under Models. The pack and source selection are device-local. The runtime accepts 16 kHz mono samples, uses Dictionary vocabulary for context, and returns timed words, punctuation, capitalization and paragraph boundaries. Dictation saves text, not a timestamp editor or speaker labels. Float checkpoints and training, export and browser tools are outside the Apple runtime.

Rebuild the static library with `bash VoiceIQCore/Vendor/TinyASR/build.sh` on a Mac with Xcode and rustup. To update the catalog, check out the same upstream revision including `models`, run `python3 VoiceIQCore/Vendor/TinyASR/catalog.py /path/to/models > VoiceIQCore/Sources/LocalModels/TinyASR.json`, and match the revision in `TinyASRPack`. The runtime and model files must match. For an isolated test with the public whisper.cpp `samples/jfk.wav`, set `TINYASR_SAMPLE` to its absolute path and run `swift test --package-path VoiceIQCore --filter testTinyASROfflineSample`. The test downloads two packs, checks manual English and keyless cross-pack recognition in recorded and live modes, then removes the selected pack and checks that recording stays blocked.

## Cloud settings

Add or approve a key in Settings → Advanced on Mac or Settings → Provider keys on iPhone and iPad. Choose the provider and Standard or Live under Dictation. Standard sends the recording after you stop. Live can send audio as you speak and retry the full recording if the stream fails.

If Keychain saves the key but not your approval, uploads to that provider stay blocked. Retry with **Allow uploads** on Mac or **Review and use** on iPhone or iPad. You don’t need to paste the saved key again.

Mac setup distinguishes a failed key save from a blocked approval. If AssemblyAI is unreachable, setup reports an unverified key only after both saves succeed. On iPhone, History points to Settings › Provider keys when a dictation needs approval or the provider rejects the key.

## No key

Cloud transcription needs an approved key. Without a ready local pack or an approved cloud route, the iPhone keyboard opens VoiceiQ for setup before recording. Notes and meetings can still be recorded. If a cloud dictation reaches transcription without an approved key, VoiceiQ saves it in History as `queuedForRetry` with reason `approval`. Approval lets pending audio retry automatically with a connection. Recovered text goes to History, not the active text field. A provider rejecting a submitted key is a different failure (`auth`) and does not put a fresh dictation in the automatic queue.

On upgrade, everyone must approve each provider again on each device. An old installation could have used local speech even with no saved source. `KeychainStore.loadAPIKey(for:)` requires a new device-only marker. Neither key sync, old consent, a provider change nor a legacy source preference grants it. Older versions on other devices keep their own settings.

## Meetings

On Apple silicon Macs and iOS, turn on **Also transcribe meetings on device** under TinyASR. Before going offline, download the language packs you need and **Meeting speakers**. New meetings use the same spoken language setting as dictation, but transcribe after you stop even if dictation is live. Earlier meetings retain their original local or cloud route. A missing selected pack or speaker model blocks local transcription. Restore the files and press Retry. Notes wait for an approved key and a connection once the transcript is saved. Chat uses the cloud too.

VoiceiQ downloads pyannote community-1 from Hugging Face (21.6 MB, pinned in `SpeakerDiarizerManifest`) on request or when first needed. iOS asks before using cellular data. The Mac runs `LocalMeetingJob` in a helper and iOS runs it in process. Both return speaker intervals and voice embeddings. VoiceiQ matches the intervals with timed words. It can recognize previously named voices with enough speech. Unknown, short or ambiguous voices may stay numbered. [Voiceprints](MEETINGS.md#names-from-voices) stay with the meeting and sync with it through iCloud.

Deleting the speaker model in Settings removes the download, not the meeting or its voiceprints. Upgrade cleanup removes only the named obsolete speech model directories under VoiceiQ’s `Models` folder. It leaves unknown folders, recordings, text, speaker models and shared Core ML caches alone.
