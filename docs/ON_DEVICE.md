# On-device speech

VoiceiQ can transcribe dictations on the Mac, iPhone or iPad instead of
sending audio to AssemblyAI. With an AssemblyAI key stored, AssemblyAI is the
default; without one, on device is, so VoiceiQ dictates with no key or account
(see [No key](#no-key)). The models are Cohere
Transcribe 2 and Transcribe 2 Nano (Cohere, open weights, Apache 2.0),
run on the Mac through transcribe.cpp from Handy's Q8_0 GGUFs, and on iPhone
and iPad (Nano only) as Fluid Inference's Core ML conversion through
FluidAudio's `CoherePipeline`. Meetings are always
transcribed by AssemblyAI; pyannote community-1 tells a call's far-side
speakers apart on the Mac and gives every meeting's speakers a voice for
naming, on the Mac and the iPhone ([Meetings](#meetings)). With writing Off, an on-device
dictation is tidied by rules on the device, with no model, so no model
service sees the words. Finished text still syncs to your own iCloud like any
dictation.

## Settings

On Mac and iPhone, changing **Cloud provider** immediately renames the cloud
option in **Dictation** and **Writing rules** to AssemblyAI or Gemini.
The Speech section saves each choice separately. Switching providers keeps
an explicit **On device** or **Off** selection.

iCloud shares the cloud provider, **Dictation** source, and each provider's
**Live** or **Standard** choice. The Cohere model and its language stay on
each device. Settings explains when a device uses a fallback:

- Without an approved key for the selected provider, download Cohere to
  dictate locally on a supported device.
- If Cohere is missing or unsupported, the selected cloud provider can
  transcribe audio only with a key you approved on that device.
- If the app doesn't recognize a transcription mode, it uses Standard.

These fallbacks leave the saved choices intact.

| Row | Values | Key | Default |
| --- | --- | --- | --- |
| Dictation | Selected provider, On device | `transcriptionSource` | Selected provider with a key in use, On device without one |
| Writing rules | Selected provider, Off | `cleanupSource` | Selected provider with a key in use, Off without one |
| Tidy dictation | Sentences, Messages, Lists, As spoken | `tidyStyle` | Sentences |

**Writing rules** appears only for on-device dictation. **Tidy dictation**
appears when writing is off or the selected provider has no key in use.
The writing choice decides who writes an on-device transcript:

- **AssemblyAI or Gemini**: the transcript goes to the selected provider's
  writing model as text, never as audio, with the
  built-in writing rules, your custom rules, dictionary and regional spelling
  (`PromptV1.transcriptSection`). If the writing model fails, the account has
  no gateway balance, or there is no key, the dictation is tidied on the
  device as with Off; when the writing model failed, the pill says so.
- **Off**: no writing step for an on-device transcript; it never goes to
  the provider as text. Dictations are tidied on the device (see
  [Tidy dictation](#tidy-dictation)), with the Dictionary's replacements.
  A recording the on-device model could not transcribe still goes to the selected provider with a key in use
  (see below). As with every dictation, the finished text syncs to
  your own iCloud when History sync is on (see PRIVACY.md).

These choices cover what was transcribed on device. An AssemblyAI
transcription always goes to the writing model, so "AssemblyAI transcribes,
the device writes" exists only as the fallback when the writing step fails.

Whatever this row says, Off included, an on-device dictation whose model is
missing, busy, fails or loads too slowly goes to AssemblyAI as audio when a key
is stored and AssemblyAI transcribes it. AssemblyAI's transcripts always go to
the writing model, whatever this row says.
Without a key the dictation fails and stays in History for Retry.

A decode that runs and hears no words (silence, noise) is not a failure: it
is an empty dictation, judged like an empty AssemblyAI transcript, and its
audio never goes to AssemblyAI. Sessions return nil only when the model could
not run (stop, load or decode error, helper disconnect, timeout); an empty
decode is an empty `LocalSpeechOutput` (`EnglishText.output`), and
`LocalTranscriber.finish` throws `TranscriptionError.emptyTranscript` for it.
History's Retry and launch recovery follow the same rule.
Screen context, when on, sends the screen's text with the writing
request as it does with an AssemblyAI dictation.

Below the three choices, the models are grouped by their job, each group
under its own header (`SpeechSourceSection`, the same on Mac, iPhone and
iPad):

| Group | Rows | Shown while |
| --- | --- | --- |
| On-device transcription | Cohere Transcribe 2 and 2 Nano on the Mac, Nano on iPhone and iPad (the checked one is used, with its Language picker while Dictation is On device) | Dictation is On device |
| Meeting speakers | Speaker Separation | It is on disk, downloading, or failed with Retry (the first meeting that needs it downloads it; an iPhone on cellular data asks first, and a failed download is tried again by the next meeting) |

A group whose choice is not On device still shows while one of its models is
on disk, downloading or failed, with a note that it is not used, so the model can be
deleted or the download cancelled.

**Languages.** An AssemblyAI dictation uses Settings → Dictation →
Language (`DictationLanguage`): English by default, one of STT-3.7's 32
languages, Detect (STT-3.7 works out the language and each switch among its
languages), or a language only Universal-2 has, transcribed after you stop.
The writing rules keep each language in its own script. With Dictation On
device, the transcription group's Language picker applies; the writing step
is told no language, and an AssemblyAI fallback uses the Dictation language.
Meetings get no language setting: AssemblyAI detects each track's language.

## Models

Before a Mac download starts, VoiceiQ checks for space for the model and
[meeting recordings](MEETINGS.md#low-disk-space-on-mac). It leaves 1 GiB for
recordings, or 2 GiB if the full Cohere Transcribe 2 is among the downloads.
The check counts the full size of other active downloads until they finish.
If the disk fills during a download, the retry message includes the same
recording reserve. VoiceiQ removes the partial download before you retry.
If space is tight, wait for those downloads to finish before trying again.
This check doesn't reserve blocks against writes by other apps.

| Model | Size | Languages | Offered on |
| --- | --- | --- | --- |
| Cohere Transcribe 2 (2B, Q8_0 GGUF, `handy-computer/cohere-transcribe-2.0-gguf@c5ee570`) | 2,352.4 MB | 14 | Mac; suggested from 16 GB of RAM |
| Cohere Transcribe 2 Nano (450M, Q8_0 GGUF, `handy-computer/cohere-transcribe-2.0-nano-gguf@e964315`) | 527.8 MB | 14 | Mac; suggested below 16 GB |
| Cohere Transcribe 2 Nano (450M, INT8 Core ML, `FluidInference/cohere-transcribe-2.0-nano-coreml@e7abe352`, `q8/`) | 454.4 MB | 14 | iPhone and iPad except A14 |
| Cohere Transcribe 2 Nano (same repository, `98f452ae`, `q8/`) | 529.8 MB | 14 | iPhone 12 family, iPad Air 4 and iPad 10 (A14) |
| Speaker separation (pyannote community-1) | 21.6 MB | any | Mac and iPhone, for meeting speakers |

Both models transcribe Arabic, Chinese, Dutch, English, French, German, Greek,
Italian, Japanese, Korean, Polish, Portuguese, Spanish and Vietnamese, and
the dictation is decoded in the language picked under the model (English by
default). **Detect**, first in that picker, lets the model work out the
language itself; the transcript's language, read by `NLLanguageRecognizer`
among Cohere's 14 (`LocalSpeechLanguage.detected`), then decides whether
English number formatting and the English tidy-up rules apply. Detect left
English WER unchanged on 80 hard-audio clips (Nano 7.5%, full 7.1%, as with
English chosen); Cohere says naming the language is safer on clips under
4 s, so English stays the default.

Cohere's other built-in features, and what VoiceiQ does with them:

- **Clean transcripts** (`transcriptMode: .clean`, fillers and repetitions
  dropped): not used. On the same 80 clips it raised English WER against
  what was said from 7.5% to 8.8% (Nano) and 7.1% to 8.4% (full), dropping
  real words on accented and far-field speech (EdAcc 8.8% to 14.7%, CHiME-6
  21.6% to 27.0%); the writer and the tidy-up remove fillers instead.
- **Word timestamps**: `CohereSession` requests text only. VoiceiQ skips
  the optional alignment head and its tokenizer.
- **A full window**: a 35 s window holds at most 251 tokens, and fast speech
  can fill it and lose the window's end. A piece whose result reports
  `cappedWindows` is decoded again in pause-aligned chunks of at most 20 s
  (`CohereSession`); 1 of 480 clip runs did.
- **Diarization, vocabulary, translation**: Cohere's models have none. Tamil and the other languages AssemblyAI covers are dictated through
AssemblyAI: an on-device model would write Tamil speech as English words.
Neither model takes a vocabulary list, so the Dictionary reaches an on-device
transcript only through the writing step, the Dictionary's replacements and
sound-alike spellings.

`LocalSpeechModel.available` gives the Mac both models and iOS only Nano: no
Core ML build of the full model is smaller than FP16's 4.2 GB resident, past
what an iOS app can count on. Until the user picks one,
`LocalSpeechModel.suggested` is the full model on a Mac with 16 GB or more
(`suggested(physicalMemory:)`, 15 GiB line) and Nano everywhere else. The
choice is stored as `onDeviceSpeechModel`, only when the user picks a model.

On the Mac the VoiceiQLocalSpeech helper runs the GGUF through transcribe.cpp
v0.6.0 (`TranscribeSession`; MIT, the release's prebuilt static library with
Metal). The weights are memory-mapped, so a loaded model's pages count as the
file's, not the helper's own memory, and the OS can drop them under
pressure. transcribe.cpp cuts long audio at pauses into pieces of at most
35 s; a piece whose decode reaches the 512-token cap is a loop, and the
dictation goes to AssemblyAI (or fails without a key) instead of using it.
The full model's first load takes about 8 s on an M2 while Metal compiles
its shaders, past the 5 s a stopped dictation waits (`localColdLoad`), so
with a key the first dictation after the download can go to AssemblyAI while
the load finishes as a warm-up; later loads take about 0.1 s. The helper
frees a loaded model before it exits: ggml's Metal teardown aborts at exit
while a model's buffers are alive. On iOS, Nano's INT8 encoder runs on the CPU (`DictationCompute`) and loads
in a fraction of a second.

### Moving to the GGUF models on the Mac

Builds after 0.12 on the Mac replace both Core ML folders: the 4.26 GB FP16
full model (`Models/cohere-transcribe-2`) and Core ML Nano
(`Models/cohere-transcribe-2-nano`). They are retired folders like Fluid
Speech's below: launch records the owed download, deletes them and Core ML's
prepared copies, and downloads the selected model's GGUF
(`Models/cohere-transcribe-2-gguf` or `-nano-gguf`) when Dictation is On
device. A stored `cohereTranscribe2` or `cohereTranscribe2Nano` choice stays
as it was; a Mac with no stored choice follows the 16 GB line, so a 16 GB Mac
that used Core ML Nano downloads the 2.35 GB full model.

### Replacing Core ML Nano on iPhone and iPad

FluidAudio [measured slower decoding on A14](https://github.com/FluidInference/FluidAudio/commit/e05cb63), so those devices keep v4. Other devices use the v5 INT8 decoder and its separate cross-attention model. Both the download and `CohereSession` use `NanoDecoder.current`.

The v3 encoder and v4 decoder square inputs with multiplication. The original
graphs used fp16 `pow`, which can produce repeated apologies or punctuation
on [some Neural Engines](https://github.com/FluidInference/FluidAudio/issues/1242).
On launch, VoiceiQ removes `Models/cohere-transcribe-2-nano`. If the old
download was verified and dictation is set to On device, VoiceiQ downloads
the replacement into `Models/cohere-transcribe-2-nano-coreml` on A14 or
`Models/cohere-transcribe-2-nano-coreml-v5-int8` elsewhere. Launch also
retires the other decoder's folder under the same rules. The usual
cellular confirmation applies. A cancelled download needs no replacement.
If the old folder cannot be removed, the next launch retries cleanup without
restarting a replacement the user cancelled.

If you roll back to a v4-only build after installing v5, reconnect to the
internet and download Cohere Transcribe 2 Nano again in Settings before
dictating offline. The older build cannot use v5 or restore v4 on launch.

On iPhone and iPad the model loads in the app's own process, which iOS ends
past its memory limit. As in Hex, a dictation, a Retry or a warm-up loads Nano
only when `os_proc_available_memory` reports at least 1,000 MiB free
(`LocalTranscriber.loadMemory`); a device reporting 0 has no room. The check
runs only once the model is downloaded and free, so a missing model never
reads as a memory problem. With too little memory the model is not loaded
(`LocalTranscriber.Start.notEnoughMemory`, noted in the session log): with an
AssemblyAI key the dictation goes to AssemblyAI. Without one, AssemblyAI's
`.auth` refusal is reported as `TranscriptionError.notEnoughMemory`
(`LocalTranscriber.fallbackError`): a dictation fails with "Not enough free
memory. Close some apps and Retry from History." and stays in History with
error code `memory`, and a Retry fails with `TranscriptionError.notEnoughMemory`
("Not enough free memory. Close some apps and try again."). The reason is kept
per dictation and per Retry, so a background retry never changes what a live
dictation reports. The Mac, whose model runs in a helper, and the Simulator
have no limit and always load.

### Moving from Fluid Speech

Builds after 0.12 replace Fluid Speech Mini and Pro (Parakeet TDT 0.6B v3
fine-tunes) and the English tools pack (Silero VAD and the Parakeet CTC model
that corrected Dictionary terms in Parakeet's output). At launch,
`FileLayout.removeRetiredModels` deletes their folders (`Models/parakeet-v3`,
`Models/fluid-speech-pro`, `Models/english-tools`) and Core ML's prepared
copies, which frees up to about 1.8 GB. A stored `parakeet`, `fluidSpeechPro`
or `nemotron` choice no longer parses and reads as the suggested Cohere model;
a stored language Cohere lacks reads as English. When a retired speech model
was downloaded and Dictation is On device, the suggested Cohere model starts
downloading by itself, and each launch tries again until it is ready
(`LocalModelStore.replacementDue`); cancelling or deleting it in Settings, or a
launch with Dictation not On device, ends that. On an iPhone the launch first waits up to 3 s for the network monitor;
on cellular data it asks "Download on cellular data?" on whatever screen is
open, and starts by itself once the phone is on Wi-Fi. The replacement is
recorded as owed before the retired folder is deleted, so a launch cut short
in between still downloads it. A retired folder with no verified
download (a cancelled one) is deleted without a replacement. Until it is ready, dictation goes to AssemblyAI when a key is
stored; without one it fails and stays in History for Retry.

Each manifest pins a Hugging Face revision and every file's size and SHA-256.
`LocalModelInstaller` downloads into a staging folder, checks each file, then
renames the folder into `Application Support/VoiceiQ/Models/<name>/<revision>`.
The model rows show download progress, the size on disk once ready, and a
delete button.

On an iPhone on cellular data (an `NWPath` that uses the cellular interface or
is expensive, such as a personal hotspot), Download or Retry first asks
"Download on cellular data?" with the model's size from its manifest. Download
starts it; Cancel starts nothing. It asks once per download: a download that
has started, on Wi-Fi or after the user confirmed, never asks again, even if
the network drops and comes back or moves from Wi-Fi to cellular, and a Retry
after a failure carries the same consent. Once the model is downloaded or its
download is cancelled, the next download asks again. On Wi-Fi there is no
alert. A tap before the network monitor has reported its first path asks, as on
cellular. A tap with no network starts nothing and shows "No internet
connection", because the downloader retries a lost connection by itself and
could otherwise come back on cellular unasked. Downloads are never held for Wi-Fi and there is no setting; the
decision is `CellularDownloadConsent`, held by `CellularModelDownloads` in
memory only. The alert is attached once, on `RootView`, so it shows on any
screen, and again on the sheets that offer a download or open at launch (the
Notes tab's key sheet, keyboard setup). While such a sheet is open its alert
owns the question and the root's stands aside (`sheetAlerts`); when it closes
the root's takes it back. An alert that can't present, under any other sheet,
drops the question like Cancel, so the next Download tap asks again. Hex holds its downloads for Wi-Fi behind a "Use mobile data"
button (`9e41970e`, MIT); VoiceiQ asks instead. The Mac never asks.

On a model's first load Core ML writes a prepared copy of it for this device
into the loading process's caches, `com.apple.e5rt.e5bundlecache/<OS build>/`.
Copies of the speech models can reach about 1 GB. On the Mac only the
speaker separation model is Core ML (the speech models are GGUFs, which need
no prepared copy); it loads in the `VoiceiQLocalSpeech` helper, so its copy
sits in `~/Library/Caches/io.blue.voiceiq.localspeech`; on iOS the copies sit
in the app's `Library/Caches/<bundle id>/com.apple.e5rt.e5bundlecache`. The
cache has no per-model index, so deleting any model removes all of it
(`LocalModelInstaller.removeAll`) and the models still downloaded are prepared
again on their next load. Each launch with no model downloaded removes it too
(`FileLayout.removeStaleFiles`), which clears what 0.7.13 and earlier left
after a delete, and deletes the retired on-device writer's folder
(`Models/lfm3-omni-2b`, 1.1 GB) that 0.7.15 and earlier downloaded.

## Dictation flow

1. `DictationCoordinator` asks `localFactory` for a `LocalTranscriber` when
   the recording starts. The model loads while you speak.
2. At stop, `LocalTranscriber.finish` decodes the saved CAF. No words is an
   empty dictation (`emptyTranscript`); only a model that could not run
   returns nil, which sends the recording to AssemblyAI.
3. The coordinator passes the result to `TranscriptionServicing.write`
   (AssemblyAI writing, or the tidy-up when Off). When the writing model
   runs, the transcript goes into the field first as a draft, as with
   AssemblyAI's transcripts, and is swapped for the written text (`onHeard`;
   Mac and iPhone, wherever drafts work). With writing Off or no key in use,
   the text goes in once.
4. If the model is still loading `TimeoutPolicy.localColdLoad` after the
   recording and an AssemblyAI key exists, the dictation goes to AssemblyAI and the
   load finishes as a warm-up.

Two fixes from Hex (MIT) apply to the on-device transcript:

- **Numbers as digits** (English, both Cohere models, Mac and iPhone).
  The model's `EnglishText` writes numbers with `SpokenNumbers`, for every
  dictation: the text inserted with writing Off and the transcript the
  AssemblyAI writing step receives. "Ten to fifteen percent" → "10 to
  15%", "five dollars" → "$5", while "No one came", "I work nine to five" and
  "four ninety nine" stay as said. In normalized English, "weighs £30"
  becomes "weighs 30 pounds" in every region. Prices, ambiguous phrases
  such as "lost £30", Dictionary terms and the raw transcript stay intact.
  It replaced FluidAudio's NeMo inverse normalization, which got 32 of Hex's
  110 number cases right ("Ten to fifteen percent" → "14:50 %"), so the
  `NemoTextProcessing` trait is no longer linked.
- **Sound-alike spellings.** After the Dictionary's replacement rules,
  `SoundAlikeSpelling` gives a capitalised name that sounds like a Dictionary
  term, and is spelled nearly the same, the term's spelling: "Stacy" →
  "Stacey"; mid-sentence only, a name that just sounds the same and is at
  most two letters off, as in "Let's invite Jeff" → "Let's invite Geoff"
  ("Jeff fixed it" stays). Spellings Indian names share also count as the
  same: "ee" and "i", "oo" and "u", "th" and "t", so Parakeet's "Sreeni",
  "Puja", "Prashant" and "Kirti" take the Dictionary's "Srini", "Pooja",
  "Prashanth" and "Kirthi". English only. It runs on the text inserted as
  transcribed or tidied (writing Off, no key, or the writing step failing).

History's Retry and launch recovery use `OnDeviceFirstTranscription`: the
saved recording goes to the on-device model first, then AssemblyAI when a key is
stored. With no key nothing is sent (`AssemblyAIClient` refuses to send).
`DictationRoute.isAvailable` (a key, or the selected model downloaded) decides
whether VoiceiQ asks for an API key, so fully offline use needs no key.

### No key

An unchosen `transcriptionSource` follows the Keychain: AssemblyAI while a key
is stored, On device while none is (`SettingsStore.dictationSource`). A choice
the user made is kept either way. Adding a key to an install that never chose
switches it to AssemblyAI, and removing the key switches it back.

On the iPhone and iPad, Settings › Speech model (`KeysView`) shows, while no
key is stored, an "On this iPhone" card first: a download button for the
selected model, its progress, and "Ready" once on disk. Downloading from it
also picks On device, so it overrides an earlier AssemblyAI choice. Below it
the AssemblyAI card reads "Use your own AssemblyAI account (optional)". Saving
a key there first shows `AssemblyAIConsentSheet`, which lists what goes to
AssemblyAI (dictation audio, dictation text with its writing context, Notes
audio and questions) and saves the key only after "Agree and use AssemblyAI".

Replacing a key on a device that already agreed saves it without the sheet.
Consent is per device: `KeychainStore.hasAssemblyAIConsent`, a this-device-only
Keychain item (account `assemblyai-consent`), which neither iCloud Keychain
nor an iCloud backup restored to another phone carries. On the iPhone and
iPad, `KeychainStore.loadAPIKey()`, which every AssemblyAI call and
`hasModelKey` read, returns nil until it is set, so a key that arrives from
another device through iCloud Keychain sends nothing and the device stays on
device. The key card shows such a key as "Not in use" with "Review and use",
which opens the same sheet. `storedAPIKey()` reads the key whatever the
consent, for that card only. Removing the key, on this device or on another one (the iPhone notices
within about 15 seconds, or at its next launch), clears consent. A
device-only key saved by a build from before the sheet keeps working
(`keepConsentForDeviceOnlyKey`, at launch and each time the app comes to
the foreground; at launch it runs before `followSyncedKey` moves that key
to iCloud Keychain), so with a key stored nothing changes. The Mac needs no consent.

Notes still need AssemblyAI. Without a key the Notes tab shows "Notes use your
own AssemblyAI account" above the recorder, with "Add your AssemblyAI key";
a note recorded without a key waits and is transcribed once one is added.

On the Mac, the menu bar says "Download the free speech model in Settings →
Dictation" (Apple silicon) until a key or the model is there, and the
first-run window comes back on launch until either is, unless the user
finished it once. Its key step reads "Use your own AssemblyAI account
(optional)" and says dictation works on the Mac without one; "Skip, dictate
on device" starts the model's download, so it is usually ready by the Try it
step. On an Intel Mac, which can't run the model, the step says so: there a key is needed to dictate, and "I'll add it later" only moves on. With no key, iPhone Settings hides Cost, which lists
AssemblyAI's prices.

On the Mac the model runs in the `VoiceiQLocalSpeech` helper process
(`LocalSpeechHelper`). On iOS it runs in the app (`LocalSpeechInference`), and
`ModelWarmer` prepares the Core ML cache in a background task after an OS
update.

## Meetings

Meetings are always transcribed by AssemblyAI, and named on top of
whatever transcript they have ([MEETINGS.md](MEETINGS.md#names-from-voices)). On-device meeting transcription
(Fluid Speech plus pyannote, `LocalMeetingTranscriber`) was removed in
0.7.18: on six AMI meetings it scored M1–M4 87.5 / 45.7 / 69.6 / 57.3, under
the 90 the scorecard asks of on-device work
([activity](../activities/2026-11-27-meetings-gemini-only.md)). The speaker
model stays: `MeetingTranscriber.splitFarSide` runs pyannote community-1 on
the far-side track and lays its stretches over AssemblyAI's words
(`FarSideSpeakers`). Nothing passes `LocalMeetingJob` a speech model any more.

A meeting that cannot reach AssemblyAI (no key, offline, a timeout, a transport
error or 5xx, a per-minute rate limit) keeps its audio and is marked as waiting (`MeetingMeta.waitsForService`).
`MeetingEngine.transcribeWaiting` sends it again at launch, when the network
comes back, when a key is saved, and on a timer (5 minutes, doubling to an
hour) while it waits with a key, since AssemblyAI recovering or a quota reset
raises no other signal. The step that failed runs again: a meeting
that failed while writing notes gets only its notes, so transcript edits stay
and a synced meeting without audio recovers; one that failed while
transcribing (also Redo transcript and notes) is transcribed again.

## Tidy dictation

With writing Off, `AssemblyAITranscriptionService.write` tidies a
dictation (and, when the writing step fails, an AssemblyAI one) with rules and no model (`Tidy`, adapted from Hex's dictation
styles, MIT):

1. `Tidy.spoken`: layout and marks said by name become the marks
   (`SpokenMarks`), only where the name cannot be prose: "new line" and "new
   paragraph" after a spoken mark, or set off by marks on both sides and not
   before "and" or "or" or a closing hedge such as "I think" ("Hello. New line.", "Dear Sam comma new paragraph",
   "Thanks, new line, Sam"; not "Press enter for new line", "It's official.
   New paragraph styles are live", "shoes, new line, and socks" or "She bought
   a car, new line, I think"); "open
   quote" … "close quote" or "quote" … "unquote" after a word; a lowercase
   "comma" after a greeting and who it greets ("Dear Sam comma", "Hi team
   comma please review"; not "Hi comma club members", "Hey Comma", a name,
   or "Note, comma, goes inside the quotes"); "question mark", "exclamation mark" and "full stop" after a
   clause of two words or more, or one word said on its own such as "great"
   or "really", at the end of a line or before a word that
   opens a new clause ("ready exclamation mark please test it", "Great
   exclamation mark see you soon"; not "Double exclamation mark" or "The
   Unicode question mark is U+003F"). None after an article, a quantifier, a
   preposition, a title, a describing word or an instruction about the mark
   ("an Oxford comma", "one question mark left", "came to full stop"), before
   a place ("Move question mark to the end", "Add comma then space"), or within
   two words of another mark's name ("Replace comma with period"). Not
   "colon" (the organ, and a surname: "Hi Colon"), "period", "semicolon", "slash", "underscore", "hyphen",
   "hashtag" or "at sign", which are prose words too ("a trial period",
   "semicolon rules", "to slash costs", "look at sign language"). A Spanish
   dictation gets only the layout words ("nueva línea"): "coma", "dos
   puntos" and "guion" are words too. Other languages get none. In English,
   then:
   - Spoken email addresses join (`SpokenAddresses`): "priya dot sharma at
     the rate gmail dot com" → "priya.sharma@gmail.com", only with a
     spoken domain or one the model glued to "rate" ("rategmail.com"), at
     the end of a sentence, before "and" or "or" and another address, or
     before a comma and "please" or "thanks". The mailbox opens the sentence
     or a clause, or follows a word that introduces an address ("is", "to",
     "mail", "email", "cc"…). "at the rate of 5%", "grew at the rate
     Amazon.com", "grew at the rate Amazon dot com predicted" and "Prices
     rose at the rate gmail dot com" stay, and so
     does an address in quotation marks, which may be a literal password.
   - Hesitations ("um", "uh", "er", "hmm"; not "ah", "err", "uh huh", a
     unit after a number such as "5 um", a name such as "Mr. Um", or one
     spelling an identifier such as "um underscore server") go with their commas
     (`Hesitations`); a comma that only marked the pause goes too ("call
     her, uh, tomorrow" → "call her tomorrow").
   - A spoken self-correction keeps only the correction when it swaps like
     for like and ends the sentence (`SpokenRepairs`): a day, or one number
     for one with as many digits ("Meet on Tuesday, no wait, Wednesday." →
     "Meet on Wednesday."; "15,000, I mean, 50,000 dollars" → "50,000
     dollars"; not "Call 555 1234, I mean, 5", "Room 101, I mean, 2", or a
     unit after a number that names something, "Flight 101, I mean, 102
     minutes", which may say how long flight 101 is). Not names: "I met John, I
     mean, Seriously." has a capital that is no name. The cues
     are "no wait", "wait no", "I mean", "make that" and "or rather".
     When "not" repeats the word after a cut-off, the tidy-up keeps both
     words and fixes the punctuation: "Tuesday- not Tuesday, Wednesday"
     becomes "Tuesday, not Tuesday, Wednesday". This also applies when
     the cloud writer fails. **As spoken** keeps the original mark.
     Everything else stays as said, cue included: "scratch that", "actually",
     a restated clause ("I want, I mean, I need"), a list item or a new
     clause could each drop a word the speaker meant ("We met on Friday, I
     mean, Monday works too").
   - Disfluencies go where the words leave no doubt (`SpokenDisfluencies`,
     the cases Hex's cleanup guard admits without its tagger model): a
     repeat of function words that cannot end a clause ("I I think", "the,
     the office", "in the, in the morning", "w- we"); a false start of an
     auxiliary and a pronoun restarted the same way ("Did you, have you seen
     it?" → "Have you seen it?"); and "like" or "you know" set off by commas
     ("I went, like, to the store." → "I went to the store."). Kept: "I had
     had enough", "I know that that works", "Whatever you do, do it",
     "really, really", "Priya, Priya", "a bag of tea, a bag of tea", "If you
     can, call me", "it was like a dream", "Like, comment and share", "Wait,
     you know, right?" and quoted words. "I mean" always stays: only
     `SpokenRepairs` resolves it, like for like, and it also emphasizes
     ("It's good. I mean, really good."). No name, number, hyphenated word,
     negation or "maybe", "actually", "really" is ever in the words these
     rules remove.
   - A last sentence left without a mark that asks ("can you send it",
     "what time is it") gets a question mark; "When I get home, call me"
     does not.
2. The Dictionary's replacement rules and sound-alike spellings.
3. `Tidy.styled` in the chosen style:
   - **Sentences**: each sentence capitalized and ended, English "i" as "I"
     and "gonna", "wanna", "gotta", "kinda", "lemme" written out.
   - **Messages**: lowercase sentence starts (acronyms and names with inner
     capitals keep theirs), English "i", no comma after an opening "yeah" or
     "ok", and no final full stop on a message of one line and up to three
     sentences (a title's full stop, as in "Capt. Rao", ends none).
   - **Lists**: spoken "bullet point" or "next bullet" and line breaks make lines; otherwise several
     sentences become a bulleted list, and three or more short items after a
     colon too. Opening "so", "and then" and "first" go, and no line ends
     with a full stop, a comma or a semicolon.
   - **As spoken**: steps 1 and 3 are skipped; only extra spaces go.

Each language drops only its own hesitation sounds: English "er" is a word in
Norwegian and German and "um" in Portuguese, so those keep them. The rules for
"I", "gonna", "yeah" and list connectives are English only. A dictation left
with no words (only "um" and "uh") is an empty dictation, as the writing model would
make it. Numbers are already digits before step 1 (`SpokenNumbers`). French
drops "euh" and "heu".

The cases both writing paths are scored on (self-corrections, spoken lists,
questions, spoken punctuation, all-filler takes, instructions written down,
email addresses, numbers, mixed punctuation, other languages, and words that
must stay) are in
`VoiceIQCore/Tests/VoiceIQCoreTests/Fixtures/cleanup-cases.json`;
`CleanupCasesTests` runs each through the tidy-up. Where the tidy-up knowingly
writes less than the ideal (`written`), the case records what it writes
(`tidy`), for example "Send it to Sarah." where the writing model resolves "it" to "the
invoice".

## Measured (Mac mini M2 16 GB, 2026-12-08)

80 clips of the hard-audio set (`eval/hard-audio`, first 10 per stratum,
822 s), raw transcripts scored with `wer.py --ondevice --spoken` (WER; CER for
Tamil). The GGUF columns are what the Mac runs; the Core ML columns are what
0.12 ran, before the v3 encoder and v4 decoder update.

| | Transcribe 2 (GGUF Q8_0, Metal) | Transcribe 2 Nano (GGUF Q8_0, Metal) | Transcribe 2 Nano (Core ML, CPU) | Transcribe 2 (FP16 Core ML, ANE) | Fluid Speech Pro | Fluid Speech Mini |
| --- | --- | --- | --- | --- | --- | --- |
| English pooled | 7.6% | 7.9% | 7.6% | 7.5% | 8.1% | 8.9% |
| Tamil-accented English (monsoon_ta) | 4.3% | 4.5% | 4.5% | 4.3% | 4.8% | 3.7% |
| Other Indian English (monsoon_in) | 4.1% | 4.1% | 4.1% | 4.1% | 6.5% | 7.3% |
| Far-field (chime6) | 20.9% | 19.9% | 19.9% | 20.9% | 19.9% | 25.5% |
| Tamil (indicvoices_ta, CER) | 95.3% | 96.4% | 96.7% | 95.3% | 94.9% | 94.7% |
| Size on disk | 2.35 GB | 0.53 GB | 0.53 GB | 4.26 GB | | |
| Memory | 2.2 GB mapped weights + 0.24 GB | 0.5 GB mapped weights + 0.19 GB | 1.11 GB | 4.17 GB | 1.49 GB | 1.47 GB |
| First load / next load | 7.8 s / 0.11 s | 0.23 s / 0.08 s | 3.9 s | about 25 s once per OS update | | |
| Time for the 80 clips | 33 s | 12 s | 33 s | | | |

GGUF Nano's 0.3-point gap to Core ML Nano is formatting in two dictation
clips ("$62,000" for "sixty-two thousand", one sentence split), not
recognition. The full GGUF's first load is mostly Metal compiling its
shaders once; the weights are memory-mapped, so they count as file pages the
OS can drop, not as the helper's own memory. The Mac did not swap.

On 382 clips, Nano's English pooled WER was 6.2% against Pro's 7.2%. No model
writes Tamil: the earlier ones transliterate it, Nano does too, and the full
model sometimes writes unrelated English ("Max, I'm sorry, I'm not sure.").
In the iOS Simulator Nano matched its Mac WER (7.6%) at 1.1 GB resident.

Earlier models (cloud Mac, M4 Pro VM, 2026-11-22):

- On-device plus Gemini writing took a median 1.9–2.0 s, against 2.7 s for
  Gemini from audio.
- Without a writing step or tidy-up, the text keeps "um" and "uh" and does not collapse
  self-corrections.
