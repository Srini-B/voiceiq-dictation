# Automatic cloud languages, 2027-01-01

Cyron asked to remove the Cloud language picker on Mac and iPhone, then confirmed removal of TinyASR. A saved choice could still bias transcription after the picker disappeared, so both apps ignore local values and retire the synced preference. The iPhone keyboard uses the host app's request.

We removed the runtime, targets, catalog and download controls. Upgrade cleanup removes only the 38 known pack directories, leaving speaker identification, voiceprints, recordings and History intact. Devices with offline speech enabled need fresh provider consent. Old recordings retain their local-only marker through edits and meeting sync. Retry and crash recovery never send that audio. Notes can still use an existing transcript. Rolling back to 0.32 requires downloading packs again.

Live now uses a multilingual stream for either provider. AssemblyAI no longer uploads a WAV instead of streaming for Detect or a language outside STT-3.7. Standard and incomplete streams use unhinted recording requests. Only AssemblyAI dictation opts Universal-2 into switching. Meeting notes follow the previous Detect policy. See [provider documentation and limits](../docs/PRIVACY.md#cloud-languages). We made no paid calls, so these are documented capabilities, not accuracy measurements.

The first Core run exposed four regressions in English correction and cleanup. An English-only hint also classified clear Portuguese, French, Spanish and Indonesian controls as English, so we rejected it. After the separate speech-repair rollback, the remaining handling is for hesitation-only text such as “Um, uh.” without a provider label. A Portuguese regression case protects “um” from English filler removal.

On the pre-rollback base, the Mac mini built both unsigned targets from scratch. Nine arm64 binaries per app contained no TinyASR engine, and neither app bundled its resources. The remaining symbols belonged to the saved recording metadata. Both apps retained the speaker diarizer.

On that base, 922 Core tests passed, including offline recovery and meeting cache protection. One keyboard layout test skipped and the safety filter excluded 31. The separate clipboard check passed and restored identical bytes. With the rollback applied, all 26 selected cloud dictation tests passed (two excluded), including the Portuguese and English cases above.

Native previews with the rollback applied showed automatic detection in Standard and Live, the Tamil warning in AssemblyAI Live, and the correct key setup path on each platform. The previews used synthetic key state. No installed app or physical iPhone was tested.

After #514, both builds passed, as did 893 Core tests and the guarded clipboard check (one layout skip, 28 safety exclusions). Synthetic upgrade probes reopened old History rows and checked provider approval. Neon’s first pass on #515 scored 93 with three Low findings. We now retire the old device-only approval on offline upgrades so resetting preferences cannot restore it, recover interrupted notes from saved text despite a stale wait flag, and replace obsolete download instructions on failed offline transcriptions.
