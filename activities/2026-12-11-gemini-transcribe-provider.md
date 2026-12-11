# Gemini Transcribe 1 as a second cloud provider (2026-12-11)

cyron asked for Google's Gemini Transcribe 1 next to AssemblyAI, for dictation and meetings on the Mac and iPhone, without realtime. The writer is the Gemini model VoiceiQ used before AssemblyAI. That was `gemini-3.8-flash`: it is `GeminiClient`'s default `writingModel` in 1f5b098e^. No funded Gemini key exists yet, so everything was built from Google's published docs (ai.google.dev/gemini-api/docs/transcribe, interactions API reference, files, background execution and API errors, read 2026-12-11) and tested against replies written in the documented shapes. **Nothing here has met the live API.**

## What a user gets

- A Gemini key, saved like the AssemblyAI key and synced through iCloud Keychain. On the Mac it goes in Settings › Advanced; on iPhone, in Settings › Keys. The two keys sit side by side, and removing one leaves the other.
- A Cloud section in Settings › Dictation picks the provider for this device. The choice does not sync, so a Mac and an iPhone can differ. An unset choice stays AssemblyAI unless only a Gemini key is present.
- Dictation with Gemini, in one of two modes under "Gemini writes":
  - Writing rules (default). Gemini Transcribe 1 hears the recording after you stop, with your Dictionary as `custom_vocabulary` and the dictation language as a hint. The transcript shows as the draft. Gemini 3.8 Flash then writes it with the same prompt, rules and context AssemblyAI's writer gets.
  - Smart transcription only. Transcribe 1's smart mode removes fillers, applies spoken corrections and formats numbers and lists. Dictionary replacements run after it. There is no writer call and no draft.
- Meetings with Gemini go through the same `MeetingTranscriber`, so speaker labels feed the on-device voice naming unchanged. Markdown and Granola import, notes, chat and History retry run on whichever provider is picked.

## Transcribe 1 features: used or skipped

| Feature (docs section) | Used | Why |
| --- | --- | --- |
| Pre-recorded transcription, `gemini-transcribe-1` | Yes | The provider's speech model. |
| Gemini Transcribe Live 1 | No | cyron: no realtime. |
| Language hints, `language_codes` (Language detection and hints) | Yes | The dictation language maps to a BCP-47 locale from the supported-languages table. English follows the device region (en-IN, en-GB, en-US). Detect, or a language the table lacks, sends none, so the model detects the language and follows code-switching. |
| Custom vocabulary, up to 1,000 terms | Yes | The Dictionary's spellings. AssemblyAI keyterms were dropped after Karen became Karan, so cyron should check names (below). |
| Speaker diarization, up to 8 speakers on ≤15 min | Yes, meetings | See the next section. |
| Word-level timestamps | Yes, meetings | Combined with diarization in one request, as "Word-level timestamps" allows for ≤15 min. |
| Smart mode | Yes, optional | "Gemini writes: Smart transcription only". Dictations only, since the docs (Limitations) exclude it from diarization and timestamps. |
| Voice editing with `source_text` | No | VoiceiQ inserts at the cursor and has no "edit this selection by voice" mode. Spoken corrections inside one dictation already work in smart mode. |
| Background mode (Best practices) | Yes | Audio over 10 minutes. The stored interaction is deleted once read. |
| Files API | Yes | Audio over 14 MB (inline requests are capped at 20 MB, and base64 adds a third). The file is deleted once heard. |
| `store: false` | Yes | Every request that isn't background. |

## Speaker separation follows the docs

cyron (via the Space, 2026-12-11) quoted the launch post ("For recordings under 15 minutes, Gemini Transcribe 1 can separate up to 8 speakers cleanly in a single request") and asked for the documented approach.

- One request covers up to 15 minutes and 8 speakers ("Speaker diarization"). A Gemini meeting window is 10 minutes of speech plus reference clips of known speakers, so it stays under 15 minutes.
- For longer audio, the docs say to "split recordings into segments of 15 minutes or less" (the note in "Speaker diarization", repeated in "Limitations"). The windows are those segments. A window that still comes out over 15 minutes, which should not happen, goes without labels: the docs' other option ("disable diarization").
- The docs say nothing about keeping speakers consistent across segments. VoiceiQ keeps its existing model-agnostic linking (`SpeakerLinker` reference clips, then on-device voice naming). With a limit of 8 voices a request, a Gemini window carries clips of at most 7 known speakers, those heard longest, so one label is left for a new voice. AssemblyAI has no published limit and is unchanged.
- Settings says so: in a meeting of more than 8 people, the least-heard voices may come back as new speakers to rename.

## What Gemini lacks, handled

- No live transcript while speaking. Gemini dictations upload after key-up, so they finish later than AssemblyAI's streamed ones. Settings › Dictation › Cloud says so.
- Free-tier keys allow Google to train on requests. Settings and the iPhone consent sheet say so.
- Errors, mapped from api-errors:

| Reply | Result |
| --- | --- |
| 400 `API_KEY_INVALID` | Key rejected |
| 400 `failed_precondition`/billing, or 402 | "Your Gemini project has no billing or credit" |
| 429 `quota_exceeded` or a PerDay quota | Daily limit |
| Other 429 | Waited out once if 8 s or less, otherwise a retryable rate limit |
| 403/404 | Model unavailable |

  The key goes only in the `x-goog-api-key` header, never in a URL or log.

## Cost estimate against ₹400 a month

These come from list prices read 2026-12-11, not from billed calls, at ₹85 to the dollar:

- Transcribe 1: $1.25 per million audio tokens (25 a second) and $7.50 per million output tokens. Text input, the vocabulary, is assumed to cost the same as audio.
- Gemini 3.8 Flash: $0.75 in and $3.75 out until 2027-01-01, then $1.50 and $7.50.
- The writer prompt is about 7,500 tokens, a quarter of them cached (activities/2026-11-26-prompt-cost.md).

| | Now | From 2027-01-01 |
| --- | --- | --- |
| 20 s dictation, Transcribe 1 (500 audio tokens, ~60 out, ~600 vocabulary tokens) | $0.0018 | $0.0018 |
| 20 s dictation, writer | $0.0045 | $0.0090 |
| **20 s dictation, total** | **$0.006 ≈ ₹0.54** | **$0.011 ≈ ₹0.92** |
| 20 s dictation, smart only | $0.0018 ≈ ₹0.15 | same |
| Meeting hour, Transcribe 1 (≈90k audio tokens plus ~20% reference clips, ~10.5k out) | $0.22 | $0.22 |
| Meeting hour, notes on Flash | $0.02 | $0.04 |
| **Meeting hour, total** | **≈ ₹20** | **≈ ₹22** |

₹400 buys about 740 dictations now, or about 430 from January, or about 20 meeting hours. At the owner's measured pace of about 310 dictations a month (₹334 a month at ₹1.07 each in 2026-11), dictation costs about ₹170 now and ₹285 from January. That leaves room for about 12 meeting hours now and about 5 from January. Smart-only dictation costs about a quarter as much as dictation with the writer now, and a sixth from January.

## Verification

- `GeminiClientTests` covers the following against a local scripted server and the fixtures in `Tests/VoiceIQCoreTests/Fixtures/gemini`:
  - each request's shape, with the key in the header;
  - smart and verbatim options, and the 1,000-term cap;
  - parsing of the documented reply, segment and word annotations;
  - background polling and deletion, and dropping diarization over 15 minutes;
  - the four documented refusals;
  - the writer's generateContent call;
  - language hints and cost;
  - the 7-speaker anchor cap.
- The Mac mini ran `swift test` and both unsigned builds (results in the PR).
- Neon did not review this change (quota out until 2026-12-13). It is listed in `activities/neon-deferred-reviews.md`.

## What cyron must check on the released app

With a funded Gemini key, in test mode, never in Hindi:

1. Save the key on the Mac. Within a minute it should show on the iPhone (iCloud Keychain), and "Use Gemini" should work there.
2. Settings › Dictation › Cloud: pick Gemini and dictate 20 s of English. The draft should appear after key-up, then the written text. Check the cost row in Settings › Cost (expected about ₹0.5).
3. Switch "Gemini writes" to Smart transcription only and dictate a spoken correction ("at 5, no, 6 pm"). Only the corrected time should go in.
4. Dictate the Dictionary names that went wrong with AssemblyAI keyterms (Karen and Karan, Rowan and Rohan). If Gemini pulls them toward Dictionary words, custom vocabulary needs to be turned off.
5. A Tamil-English mixed dictation with Language set to Detect.
6. A meeting of 20 minutes or more with 3 or more people. It should have stable speaker labels across the windows, voice names applied, and notes.
7. Import a Markdown or Granola meeting and make notes with Gemini. Retry a failed dictation from History with Gemini picked.
8. Enter a wrong key, then a key on a project with no billing. Each should give its own message, and no key should show in the debug log.
