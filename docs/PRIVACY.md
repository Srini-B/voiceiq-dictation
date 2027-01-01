# Privacy

## The promise

Dictation and meeting transcription send audio directly to AssemblyAI or Gemini using your key. They require internet access and explicit approval on each device. Approval includes queued and interrupted cloud recordings, which can retry automatically. A synced key or provider choice alone never authorizes uploads.

The former **Writer cleanup for dictation** switch no longer applies. Even if you turned it off, an approved provider can receive your transcript and enabled context again on Mac and iOS. Gemini dictation in **Transcription alone** mode still skips the separate Writer request.

If this device had offline transcription turned on, approve a provider again for new recordings. [Recordings made for offline transcription](ON_DEVICE.md#upgrading-from-offline-transcription) stay local even after approval. Saved text remains available. Notes and chat still use the approved provider for text. Your usual iCloud sync settings still apply.

The 21.6 MB [speaker model](ON_DEVICE.md) downloads from Hugging Face when first needed. It runs locally. The keyboard’s
typing model downloads from GitHub by itself on Wi-Fi (below).
There is no VoiceiQ server, no account, no analytics, no telemetry.
Everything else stays on your Mac. The code is open — verify all of this.

With no usable key, nothing is sent and the recording stays on your Mac.

## Cloud languages

On Mac and iPhone, including keyboard dictation, **detection** identifies the language without a manual choice. **Code-switching** means the provider can transcribe more than one language in the same dictation. VoiceiQ sends no language hints, even if an earlier version saved or synced one. Choose the provider and timing in Settings → Dictation → Cloud.

| Provider | Live | Standard |
| --- | --- | --- |
| AssemblyAI | [STT-3.7 Realtime](https://www.assemblyai.com/docs/streaming/multilingual-transcription) detects and switches mid-sentence across 32 languages by default. Per-turn language labels are optional and not required for switching. | [STT-3.7](https://www.assemblyai.com/docs/pre-recorded-audio/code-switching) switches mid-sentence across 32 languages with `language_detection: true`. VoiceiQ also lists Universal-2 and sets `language_detection_options.code_switching: true` for that fallback. |
| Gemini | [Transcribe Live 1](https://ai.google.dev/gemini-api/docs/live-api/live-transcribe.md) detects and switches across 88 languages with `languageCodes` omitted. Live sessions last up to 10 minutes. | [Transcribe 1](https://ai.google.dev/gemini-api/docs/transcribe.md) detects and switches across up to 93 languages with `language_codes` omitted. Google does not guarantee every mid-sentence switch. |

For **English and Tamil**, use AssemblyAI Standard. [Universal-2 lists Tamil among its 99 languages](https://www.assemblyai.com/docs/pre-recorded-audio/supported-languages#universal-2). It detects up to two languages and supports switching between English and one other language. Below 0.3 confidence for the other language, or with two non-English languages, it routes to the more confident one. The [default detector](https://www.assemblyai.com/docs/pre-recorded-audio/language-detection) excludes nine languages and works best with 15–90 seconds of speech. Short phrases and English-dominant recordings can miss Tamil. Neither Gemini transcription guide lists Tamil. A complete but incorrect Live result does not trigger a second request.

## What leaves your machine (the complete list)

1. **Cloud dictation**. On Mac and iPhone, choose **Settings → Dictation → Cloud → Transcription**
   separately for each provider. This choice syncs through iCloud. Standard is the default
   for both providers and sends audio only after you stop. Live sends audio as you speak
   and uses the stream's final text. Only if the stream fails or is incomplete does
   VoiceiQ send the recording for a second transcription. Both can then incur charges.
   Cancelling closes the connection but can't recall audio already sent.
   Neither choice changes meetings.

   With AssemblyAI, Live streams to STT-3.7 Realtime. Standard and failed or incomplete streams send
   the FLAC recording after you stop. AssemblyAI transcribes the recording
   with STT-3.7 or Universal-2. Then the transcript and the dictation
   prompt go to the writing model (GPT-6 Luna) on AssemblyAI's LLM Gateway,
   which answers with the finished text; it never gets the audio.
   The prompt contains the built-in writing rules, your custom rules from
   Settings → Dictation, the regional spelling
   of your Mac (read from its region for each dictation), the frontmost
   app's name and the title of its focused window (a document name, a page
   title, a chat name), in Safari, Chrome, Edge, Brave, Vivaldi, Arc, Dia,
   Opera, Opera GX, Firefox (and its Developer Edition and Nightly), Zen,
   DuckDuckGo and Orion, and their other channels and installed web apps
   (such as Chrome Beta or a site added to the Dock), the host and path of the page in that window
   (never the query string or fragment, so no search terms or tokens), and
   up to 300 characters before the cursor and 100 after it in the field you
   are dictating into. No tone or category is derived from the app; the
   model reads intent from your speech and uses the app and window names
   only to tell what kind of text this is and how names on screen are
   spelled.
   **With Gemini**, Standard is the default. Live sends microphone audio
   and Dictionary vocabulary to Gemini Transcribe Live 1.
   In Standard or on fallback, after you stop, the FLAC recording goes to
   Google's Gemini API: inline in the request when it is under 14 MB, or
   else uploaded through the Files API and deleted once it is heard. Gemini
   Transcribe 1 transcribes it. Requests under 10 minutes ask Google not to
   store them (`store: false`). Longer ones run in the background, which
   needs them stored, and VoiceiQ deletes them when it has read the result.
   Then Gemini 3.8 Flash gets the same writing prompt as above. With
   "Gemini dictation: Transcription alone", Gemini uses Smart transcription to return
   the finished text and no writing request is made: no screen, field or
   window context leaves the Mac. Free-tier Gemini keys let Google use what
   you send to improve its products. A key on a project with billing does
   not.
2. **Your dictionary terms**, in the writing request only. They are not
   sent to the speech model as keyterms: on our evals (the stream in
   2026-11, the recording in 2026-12) that pulled similar-sounding names
   toward Dictionary words (Karen became Karan, Rowan became Rohan). The
   writing request carries up to 400 words and up to 10 "heard as" spellings (the
   misspelling and its correction). Gemini is the exception: its speech
   request carries up to 1,000 Dictionary words as `custom_vocabulary`, the
   way Google's docs recommend for names and product terms. Whether it pulls
   similar names the same way is not measured yet.
3. **Screen context**, while "Screen context" is on in Settings → Dictation — off
   by default since 2026-10-13. VoiceiQ captures the frontmost window (only
   that window, never the rest of the display) when dictation starts, and
   again each time another app, window, browser tab or chat channel has been
   in front for half a second during that dictation. Titles that differ
   only in a few digits or symbols (an unread count, a progress spinner)
   count as one page. A window you stay on
   while speaking is captured again every few seconds, in case you scrolled
   it. It reads the text on the Mac with Apple's Vision framework, keeps the
   window you dictate into and the seven you looked at last, and sends up to
   6,000 characters in the same writing request: the text of the window you
   dictate into, and from the windows you looked at only names and
   identifiers (words that start with a capital or read as a number, a
   path or code), not their sentences. When every name and identifier you
   said is either written as a window shows it or matches one a window
   shows, only those matches are sent, one short sentence each (what the
   speech model heard, and how the window spells it); otherwise the
   names and identifiers of each window you looked at are sent. In a
   script other than Latin, such as Tamil, Chinese or Cyrillic, every
   word counts as one. A window you looked at that shows no name or
   identifier you said is not sent at all. When several windows are sent
   and one is too long for its share, its lines that hold something you
   said go first.
   Nothing is captured while a password field
   is focused or while a password manager (1Password, Passwords,
   Bitwarden, LastPass, Dashlane, KeePassXC, Enpass, Keychain Access), the
   system's password sheet or VoiceiQ itself is in front. No image leaves the Mac; the captures stay in memory
   only until they are read and are never stored on disk. macOS asks for
   Screen Recording permission the first time this feature runs. If you deny
   access, dictation continues without screen text. Turn off "Screen context"
   to stop capture.
4. **Meeting audio**, only after you start a recording. With "Offer to record
   calls" on in Settings → Dictation (on by default), VoiceiQ watches which
   processes use your microphone (Core Audio's per-process list; nothing is
   recorded). It offers to record when a calling app (Zoom, Teams, FaceTime,
   WhatsApp, Slack, Discord, Webex, Telegram, Signal and others), the system's
   FaceTime and iPhone-call service, or a browser tab on a meeting site uses
   the microphone, or when any other app or browser page both uses the
   microphone and plays sound, which is what a call looks like. The offer
   shows in the pill. To tell a meeting page apart, it reads the browser's
   window titles and page addresses through the Accessibility API. Nothing is recorded until you accept it, press the meeting
   shortcut (⌥M by default), or start one from Settings → Meetings. While
   recording, VoiceiQ writes two tracks to
   `~/Library/Application Support/VoiceiQ/meetings/` and sends nothing. On a
   detected call, they are the microphone the call uses and the sound of the
   call app alone; other apps, music and notifications are not recorded. In
   a browser call that is the browser's sound, so other tabs of the same
   browser that play sound are recorded too. When the call app has no audio
   open as the recording starts, the recording falls back to all system
   sound and the default microphone, as with no call. A
   recording with no call detected records the default microphone and all
   system sound.
   After you stop, cloud transcription sends the stretches with speech to
   the approved provider. Notes send the transcript to the writing model
   with your dictionary terms and custom rules,
   for a summary and action items. Turn the setting off and no call detection runs.
   While a meeting records on the Mac, VoiceiQ reads names off the call
   window to name its speakers. With Screen Recording granted (asked during
   onboarding, optional), it takes a snapshot of the call window every 3
   seconds. It captures only a window of the call app, never the whole
   display; in a browser, only a window whose title is a meeting page. A
   recording with no call detected reads the frontmost calling app, and with
   none open it takes no snapshots. Each snapshot
   is read with Apple's on-device text recognition and dropped at once; it is
   never written to disk or sent anywhere. With Accessibility, which
   dictation already has, it also reads the call app's window text (name
   tags, the participants list) through the Accessibility API, so names are
   read even without Screen Recording. Either way only the name-like text and its time
   are kept, in `screen-names.json` in the meeting's folder, and only the
   names are sent with the transcript for the notes. A meeting never asks
   for Screen Recording or Accessibility itself.
   A question you type in a meeting's question box is sent to the LLM Gateway with
   that meeting's notes, transcript and your earlier questions
   and answers. The questions and answers are kept in `chat.json` in the
   meeting's folder and deleted with the meeting.
5. **Your API key**, only in the request header to AssemblyAI. It is stored in
   the Keychain, never in files or preferences. With iCloud Keychain on, the
   key syncs between your Mac, iPhone and iPad through iCloud Keychain, which
   Apple end-to-end encrypts; VoiceiQ has no server of its own. Removing it on
   one device removes it on the others. The coding agent access key stays on
   the Mac. Requests to AssemblyAI
   also carry a User-Agent naming the app version, the platform and its
   version, and "dev" on development builds ("VoiceiQ/0.8.0 (macOS 27.0)",
   "VoiceiQ/0.8.0 (iOS 27.1)"), nothing that identifies you or your device.
6. **Update checks.** Every six hours, and when you choose Check for Updates, the
   app downloads the update feed (`appcast.xml`) from the project's GitHub
   Releases (`github.com`, which redirects to GitHub's download host). The
   request carries only the app name and version and the Sparkle version in its
   User-Agent; Sparkle's system profiling is off. When an update is offered, the
   ZIP comes from the same place. GitHub sees your IP address, as with any
   download. Turn the checks off in Settings › About.

Learning from your edits never sends anything. On the Mac it
re-reads the field VoiceiQ typed into, through the Accessibility API, for up to ten
minutes after an insertion, waits until you have stopped editing for a few
seconds, and adds the short replacements you made (one to three words) to the
Dictionary as words, skipping ordinary words (anything in the macOS spelling
dictionary, checked on the Mac). They are sent like any other
dictionary term and are never applied as automatic text replacements.
Everything it reads stays on this Mac.

On the iPhone the VoiceiQ keyboard learns the same way from fixes to dictations,
always on. For up to a minute after it types a dictation, while it is on
screen and with Full Access, it reads the text around the cursor that iOS
shows any keyboard, to see which words of that dictation you replaced. It
skips secure fields and password, one-time code, username, email, URL, card
and phone fields, and any field that turns autocorrect off. Only the replaced
word and the dictated words it replaced leave the keyboard, to the VoiceiQ
app on the iPhone, which skips ordinary words as the Mac does (the iOS
spelling dictionary) and adds the rest to the Dictionary as auto-learned
words. Like every Dictionary word, they sync through iCloud to your other
devices and are sent in the writing request (item 2 above). Remove one in
Settings › Dictionary › Auto-learned by swiping it away.

## Coding agents (only if you turn it on)

Settings › Advanced › Coding agents lets coding agents on this Mac, such as
Claude Code and Codex, read your dictations and meetings (notes, transcripts
and questions, never audio). VoiceiQ itself sends nothing anywhere for this:
it answers requests on 127.0.0.1 that carry the access key you gave the
agent. But an agent sends what it reads to its own AI provider, under that
provider's terms. It is off by default; details in
[AGENT_ACCESS.md](AGENT_ACCESS.md).

## What never leaves

- Your history database and stored recordings — audio and transcript text leave
  only as part of the requests above (or to a coding agent you allowed), never
  in bulk and never anywhere else
- Your dictionary as a file, to anyone but you. Individual terms and
  "heard as" spellings are sent as described above. The
  dictionary itself (words,
  "heard as" spellings, which words are prioritized, and when entries were added or deleted) is
  kept in your own iCloud account, in VoiceiQ's key-value storage, so the Mac
  and iPhone apps share it. Your custom writing rules are kept there too, for the
  same reason, and so are your settings (including the meeting owner name and the apps Press
  Return works in), so your devices match and a reinstall gets them back.
  The cloud provider and each provider's Live
  or Standard setting sync too. Each device needs your consent before it can
  use a provider. API keys sync separately through iCloud Keychain. The final text of each finished dictation, with
  its time, length, app name and device name, is kept in your own iCloud
  account too (VoiceiQ's private CloudKit database), so History is the same
  on both. Audio, the "as heard" transcript and errors never go to iCloud.
  Deleting a dictation in History removes it from iCloud and from the other
  device. Each finished meeting's notes, transcript, speaker names,
  speaker voices and questions with their answers are kept in the same
  private database, so the Mac and iPhone share them. A speaker's voice is
  256 numbers the on-device speaker model derives from how they sound
  (not audio, and it can't be played back); VoiceiQ uses it only to name
  that person in your later meetings, once you have named them in one. Meeting audio never goes to iCloud.
  Deleting a meeting removes it from iCloud and from the other device.
  Nothing else VoiceiQ stores goes to iCloud
- Which apps you use, when you dictate, or anything you type
- Keystrokes: the event tap watches your dictation key, plus — only while a
  dictation is active — ⌘Esc (cancel), Space (the hands-free gesture), and the
  *fact that* another key was pressed (the accidental-chord guard; which key it
  was is never examined beyond its keycode, never logged, never stored, never
  transmitted). When you're not dictating, other keys pass through untouched.
- Screen context captures and meeting name snapshots are never stored on disk and
  are never attached to meeting requests.
- Telemetry: there is none. No analytics SDK, no crash uploader, no phone-home
  beyond the update check in item 6.

## What's stored locally, and your controls

- One folder per dictation (`~/Library/Application Support/VoiceiQ/recordings/`):
  crash-safe audio, transcript, metadata — this is what makes Retry and recovery work.
- Settings → Privacy & Storage: audio retention (24h / 7d / 30d / forever / never —
  "never" disables Retry), dictation retention ("Keep dictations": never / 24h /
  7d / 30d / 1 year / forever; finished dictations older than that are
  deleted with their folders, rows waiting for Retry or your attention are
  kept), plus one-click **Delete all history**.
- Meeting audio has no retention setting: it stays until the meeting is
  deleted, so a meeting can be transcribed again. Play and Download write an
  `.m4a` copy of a recording into its own folder (`playback/`), which goes
  when the recording is deleted or its audio is removed by retention;
  Download also saves one where you choose (Downloads on the Mac).
- With **Save each meeting as Markdown** on (Mac, off by default), each
  meeting's notes and transcript are also written to the folder you chose,
  as plain Markdown. Deleting a meeting in VoiceiQ leaves that file; it is
  yours to keep or delete ([MEETINGS.md](MEETINGS.md#save-each-meeting-as-markdown)).
- Places where the Mac's draft can't be swapped (`draftSkippedPlaces` in
  VoiceiQ's preferences, this Mac only, never synced): a SHA-256 hash of
  the app, the site's host and the kind of field, with the date it was
  learned. No host or address is written, though a hash can be checked
  against a guessed app, host and kind; entries older than 30 days are
  dropped at launch.
- Logs. See [DEBUG_LOG.md](DEBUG_LOG.md). The opt-in debug log (Settings ›
  Advanced) stays on the device until you export or share it. It never holds
  API keys, tokens or text the app marks private, and keeps 7 days. The
  log, and the system log, record AssemblyAI's transcript and session IDs so
  its support can find a request; no one can fetch a transcript with an ID
  alone, without your key.
- On the iPhone, the keyboard learns how you type, as Hex's keyboard does:
  where your finger lands on each key, words of your own you type, and
  word-level fixes (a word you erased and retyped, auto-corrections you
  undid, suggestions you picked), never a keystroke log. It is always on
  (Erase what it learned removes it) and never learns in password fields.
  It stays in the App Group and the keyboard's own container and is never
  sent anywhere.
- Smart context autocorrect's typing model (70 MB) downloads from Hex's
  GitHub Releases (`github.com`, which redirects to GitHub's download host)
  by itself on Wi-Fi on iPhones with 6 GB of memory or more; GitHub sees
  your IP address, as with any download. Nothing is uploaded. The model runs
  in the keyboard on the iPhone and reads only the text before the cursor in
  fields the keyboard autocorrects. Remove in Settings › Keyboard &
  Permissions deletes it.
- Local files are protected by FileVault if enabled; they are not separately
  encrypted (stated honestly).
- The speaker model stays in `~/Library/Application Support/VoiceiQ/Models` until deleted in Settings. Launch cleanup removes only known retired speech download folders, never shared Core ML caches.
- The first launch of 0.8.0 deletes the Gemini key that earlier versions
  stored in the Keychain and the Gemini endpoint and model overrides
  (`SettingsStore.removeRetiredSettingsOnce`). Nothing is sent to Google.
- The first launch of 0.7.12 deletes the OpenAI, ElevenLabs, TinyFish and
  agent-provider keys that earlier versions stored in the Keychain, their
  settings, and Agent mode's saved runs
  (`SettingsStore.removeRetiredSettingsOnce`). Those providers and features
  are gone; nothing is sent to them.
- On the Mac, launch cleanup (`FileLayout.removeStaleFiles`) removes any files
  left behind by the retired Chrome extension:
  `~/Library/Application Support/VoiceiQ/ChromeExtension`,
  `~/Library/Application Support/VoiceiQ/browser-speakers/`, and the
  `io.blue.voiceiq.browser.json` native messaging host manifests in
  Chromium browsers' `NativeMessagingHosts` folders. If you loaded the
  extension in a browser, remove it on that browser's Extensions page.

## AssemblyAI's side of the wire

Your audio and text are governed by your own terms with AssemblyAI, including
how long it keeps them and what the LLM Gateway passes to the writing model's
provider. That relationship is yours — this app doesn't broker it. Review
AssemblyAI's [terms](https://www.assemblyai.com/legal/terms-of-service) and
[privacy policy](https://www.assemblyai.com/legal/privacy-policy).

With Gemini, the same holds for your terms with Google: the
[Gemini API terms](https://ai.google.dev/gemini-api/terms) decide what
Google keeps and whether it trains on it. Unpaid keys allow training.

## Mac dictation and Universal Clipboard

When VoiceiQ pastes a dictation or leaves it for you to paste with ⌘V,
it asks macOS to keep the text on this Mac. Apps on this Mac can still
read the clipboard. VoiceiQ marks the text as transient so clipboard
managers know to skip it.

After a paste, VoiceiQ restores local clipboard contents unless you copied
something else. It skips copies marked as coming from another device.
If any item is marked as concealed, transient, or auto-generated, VoiceiQ
keeps the entire restored copy on this Mac. Ordinary copies keep their
usual Universal Clipboard behavior.

## Secure input

When a password field is focused, dictation refuses to start, and a transcript
in flight is held in History only — never inserted, never placed on the
clipboard. A password field is told by the focused field itself (its
Accessibility role or subrole, or that of one of its nearest parents, is
`AXSecureTextField`), not by macOS's system-wide secure-input flag: any
app can leave that flag on (Terminal's Secure Keyboard Entry, a password
manager, a stuck login window), so it doesn't block dictation in a field that
isn't a password field. Any field of the system's password
sheet or of a password manager (in front or as a floating panel) always
counts as a password field. A field that can't be read isn't one: in Chrome
the page's fields often can't be read, so a password field there may not be
caught, and a terminal's own password prompt (`sudo`, ssh) can't be told apart
from the rest of the terminal. The check runs
before recording, again before each insert tier, and before any draft, field
or screen text is read.

## Verify it

- Build from source (`./scripts/build.sh`).
- Watch traffic with Little Snitch or `nettop`. AssemblyAI uses
  `api.assemblyai.com`, `streaming.assemblyai.com` (Live only) and
  `llm-gateway.assemblyai.com`. Gemini uses `generativelanguage.googleapis.com`
  for both the Live socket and the recording.
- Read the prompts: they are source files. The dictation prompt is
  [PromptV1.swift](../VoiceIQCore/Sources/FormattingPipeline/PromptV1.swift), which holds
  the built-in writing rules;
  the AssemblyAI calls are in
  [TranscriptionClient](../VoiceIQCore/Sources/TranscriptionClient/), and
  meeting transcription and summarising in
  [MeetingEngine](../VoiceIQCore/Sources/MeetingEngine/).
