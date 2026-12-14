# Third-party notices

## Fonts

### Google Sans Flex
- File: `App/Resources/Fonts/GoogleSansFlex/GoogleSansFlex-Regular.ttf` (variable font), with an
  identical copy and license in `iOS/App/Resources/Fonts/` for the iPhone app
- Copyright: Google LLC / Font Bureau (David Berlow)
- License: SIL Open Font License 1.1 — see `App/Resources/Fonts/GoogleSansFlex/OFL-GoogleSansFlex.txt`
- Source: served via Google Fonts (fonts.google.com/specimen/Google+Sans+Flex); binary
  pinned in-repo. The font is used unmodified (the OFL Reserved Font Name clause
  requires renaming if modified).

### Google Sans Code
- File: `App/Resources/Fonts/GoogleSansCode/GoogleSansCode-VF.ttf` (variable font, v7.001)
- Copyright: Google LLC
- License: SIL Open Font License 1.1 — see `App/Resources/Fonts/GoogleSansCode/OFL-GoogleSansCode.txt`
- Source: github.com/googlefonts/googlesans-code (release v7.001), unmodified.

## Sounds

None — no third-party audio ships in this app. The earcons are original works,
synthesized from scratch by `scripts/generate-earcons.py` (sine fundamentals plus
soft harmonics; no samples, no recorded material) and covered by this
repository's Apache 2.0 license. See `App/Resources/Sounds/ATTRIBUTION.md`.

## Swift packages

| Package | License |
|---|---|
| [Sauce](https://github.com/Clipy/Sauce) (Clipy) | MIT |
| [GRDB.swift](https://github.com/groue/GRDB.swift) (Gwendal Roué) | MIT |
| [FluidAudio v0.18.7](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.7) (Fluid Inference), with the `Diarizer` trait | Apache 2.0; bundled dependencies retain their upstream notices |
| [Sparkle](https://github.com/sparkle-project/Sparkle) (from M8) | Sparkle License (permissive, MIT-style) |

## Vendored libraries

### Optional Cohere Transcribe 2 and Transcribe 2 Nano models

- Original models: Cohere Transcribe 2 (https://huggingface.co/CohereLabs/cohere-transcribe-2.0)
  and Cohere Transcribe 2 Nano (https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano)
  by Cohere and Cohere Labs, released 2026-12-07.
- Mac: GGUF conversions by Handy (https://github.com/cjpais/Handy, the
  `handy-computer` organisation, also the authors of transcribe.cpp), Q8_0,
  the files Handy and Hex ship:
  https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf, revision
  `c5ee570b152bafdede71a08da15a10526d889209`, `cohere-transcribe-2.0-Q8_0.gguf`,
  and https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf,
  revision `e964315c3683c5c767418452ccce0819f455ac11`,
  `cohere-transcribe-2.0-nano-Q8_0.gguf`. Converted from the CohereLabs
  checkpoints; weights unchanged except for precision.
- iPhone and iPad: Nano's Core ML conversion by Fluid Inference (INT8
  encoder): https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml,
  revision `98f452ae43451bd13c66d9a9ef697f439c5e8a61`, folder `q8/`
  (v3 encoder, v4 decoder, and vocabulary).
- License: [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0), for the
  original models and both conversions. No model card adds terms beyond it.
- VoiceiQ downloads the files unmodified, on explicit request or to replace a
  retired model the user had downloaded. Weights are not bundled with the
  app. File hashes are in `CohereTranscribeManifest.swift`.

### transcribe.cpp (Mac speech runtime)

- File: `TranscribeCpp.xcframework` from https://github.com/handy-computer/transcribe.cpp
  release `v0.6.0` (`fcdf11ce393741db1bf7a84c9d3b6d74c6684866`), a static
  library with Metal, fetched by SwiftPM by its checksum (`VoiceIQCore/Package.swift`)
  and linked unmodified into the Mac's speech helper only.
- Licenses: transcribe.cpp MIT; it bundles ggml (MIT), miniz (MIT) and Silero
  VAD (MIT). Full texts:

```
MIT License

Copyright (c) 2026 The transcribe.cpp authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

```
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

```
Copyright 2013-2014 RAD Game Tools and Valve Software
Copyright 2010-2014 Rich Geldreich and Tenacious Software LLC

All Rights Reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

```
MIT License

Copyright (c) 2020-present Silero Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Optional speaker separation model (pyannote community-1)

- Original pipeline: https://huggingface.co/pyannote/speaker-diarization-community-1
  (pyannote), with speaker segmentation by Plaquet and Bredin ("Powerset
  multi-class cross entropy loss for neural speaker diarization", Interspeech
  2023), the WeSpeaker speaker embedding (Wang et al., "Wespeaker: A research
  and production oriented speaker embedding learning toolkit", ICASSP 2023),
  and PLDA parameters from Brno University of Technology / BUT Speech@FIT for
  VBx clustering (Landini et al., Computer Speech & Language, 2022).
- Modified: Core ML conversion by Fluid Inference, https://huggingface.co/FluidInference/speaker-diarization-coreml,
  revision `df2625ac79a7ac6b65ad868fee6d80f320da4232` (fixed input shapes,
  mixed-precision storage, the FBank frontend split from the embedding model).
- License: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), as the
  repository's `NOTICE.md` scopes it to `Segmentation.mlmodelc`,
  `FBank.mlmodelc`, `Embedding.mlmodelc`, `PLDA.mlmodelc`, `PldaRho.mlmodelc`,
  `plda-parameters.json` and `xvector-transform.json`. VoiceiQ downloads only
  files from that set.
- VoiceiQ downloads `Segmentation`, `FBank`, `Embedding` and `PldaRho`
  (`.mlmodelc`) and `plda-parameters.json` unmodified on explicit request, for
  on-device meeting speakers. Weights are not bundled. File hashes are in
  `SpeakerDiarizerManifest.swift`.

### WebRTC audio processing (AEC3 echo canceller)
- File: `VoiceIQCore/Vendor/WebRTCAEC/CVoiceIQAEC.xcframework` (static library, arm64 and x86_64)
- Source: https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing at `d0569cfa50c1858ee279d77b3fc8870be6902441`, built by `VoiceIQCore/Vendor/WebRTCAEC/build.sh` together with VoiceiQ's own bridge (`bridge/voiceiq_aec.cc`, Apache 2.0)
- Licenses: WebRTC BSD 3-Clause plus its patent grant; Abseil Apache 2.0; PFFFT, Ooura FFT, the WebRTC FFT, and the square-root routine under their BSD-style terms. Full texts are in `VoiceIQCore/Vendor/WebRTCAEC/Notices/`.

## Adapted source

### Transcripted (recording space checks, model download reserves and agent activity)

- The local meeting access log follows Transcripted's bounded activity history
  and blocked request handling (`04d47df7`, `176d685d`, `12743991`, `7fcc3794`).

- Files: `VoiceIQCore/Sources/MeetingEngine/RecordingSpace.swift`,
  `VoiceIQCore/Sources/LocalModels/LocalModelInstaller.swift`
- Source: [r3dbars/transcripted](https://github.com/r3dbars/transcripted),
  commits `ee2608de`, `aa7eb70b`, and `3eecec97`

```
MIT License

Copyright (c) 2026 r3dbars

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Dictus (iOS host-app return)

- Files: `iOS/Keyboard/Sources/HostAppResolver.swift`,
  `iOS/Keyboard/Sources/HostArbiterActivation.{h,m}`,
  `VoiceIQCore/Sources/Bridge/KnownAppSchemes.swift`
- Source: [getdictus/dictus-ios](https://github.com/getdictus/dictus-ios), adapted
- License: MIT

```
MIT License

Copyright (c) 2026 PIVI Solutions

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### VivaDicta (return URL table)

- File: `VoiceIQCore/Sources/Bridge/KnownAppSchemes.swift`. Dictus ported the
  table of app return URLs and hosts with no way back from VivaDicta; ours
  takes Dictus's copy and VivaDicta's later additions (synced 2026-11-05).
- Source: [n0an/VivaDicta](https://github.com/n0an/VivaDicta)
  (`VivaDicta/VivaDictaApp.swift`), adapted
- License: MIT

```
MIT License

Copyright (c) 2026 Anton Novoselov

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Hex (Mac dictation behaviour)

- `StartToneGate` adapts the Bluetooth threshold and timeout from Hex
  `0d798b8a`, `src/dictation/audio/first_audio.rs`, in Swift.
- Files: `VoiceIQCore/Sources/InsertionEngine/TypingInserter.swift` (typing
  instead of pasting for Windows App and Chromium 155–156),
  `VoiceIQCore/Sources/AudioEngine/MediaPause.swift` (pausing Music and
  Spotify), the dropout padding in
  `VoiceIQCore/Sources/AudioEngine/AudioCaptureEngine.swift`, and the start
  tone's chord grace in `App/Sources/DictationController.swift`
- Source: [anomalyco/hex](https://github.com/anomalyco/hex) at `2a023f91`
  (`src/paste.rs`, `src/keyboard.rs`, `src/audio/recording_environment.rs`,
  `src/dictation.rs`, `src/feedback.rs`), rewritten in Swift
- Also `VoiceIQCore/Sources/AudioEngine/MacLid.swift` (the closed-lid check),
  from Hex at `afd7da22` (`src/audio/lid.rs`), rewritten in Swift
- Also the iPhone microphone choice in
  `iOS/App/Sources/Support/MobileSettings.swift` and
  `iOS/App/Sources/Session/KeepAliveAudio.swift` (input order per choice,
  Bluetooth hands-free only for Bluetooth, the warm session on the iPhone's
  mic), from Hex at `afd7da22` (`ios/HEXShared/MicrophoneChoice.swift`),
  rewritten in Swift
- Also, from Hex at `afd7da22`, rewritten in Swift: the spoken-order insert
  queue (`VoiceIQCore/Sources/SessionCoordinator/InsertTurns.swift`, from
  `OrderedOutputs` in `src/parakeet.rs`), Press Return after pasting
  (`VoiceIQCore/Sources/InsertionEngine/ReturnAfterPaste.swift`, from
  `src/dictation/yolo_mode.rs`), the calendar reader
  (`VoiceIQCore/Sources/MeetingEngine/CalendarMeetings.swift`, from
  `src/calendar.rs`) and the sound volume setting (`src/feedback.rs`)
- Also, from Hex at `bac83123e`: the call apps, call pages and dashed Meet
  titles added to `VoiceIQCore/Sources/MeetingEngine/CallApps.swift` on
  2026-12-03 (`src/meeting/detection/catalog.rs`,
  `src/microphone_activity/catalog.rs`, `src/meeting/detection.rs`)
- Also, from Hex at `43d797cbb`, rewritten in Swift: reading the pages of a
  browser's installed web apps (Google Meet as a Chrome app) when the
  browser's own pages show no call (`CallDetector.webAppPIDs` and
  `CallDetector.browserMeeting` in
  `VoiceIQCore/Sources/MeetingEngine/CallDetector.swift`, from
  `src/accessibility.rs`, `src/microphone_activity.rs` and
  `src/meeting/detection.rs`)
- From Hex `9872f26a`, adapted for explicit weight phrases only:
  `SpokenNumbers` corrects pound signs without a region-wide rewrite.
- Also, from Hex at `db515bda`: `VoiceIQCore/Speech/SpokenNumbers.swift`
  (numbers as digits, from `ios/HEXShared/Formatting/SpokenNumbers.swift`,
  added in `06ac30af` and `339a5caa`) and
  `VoiceIQCore/Sources/FormattingPipeline/SoundAlikeSpelling.swift`
  (Dictionary sound-alike spellings, from
  `ios/HEXShared/Spelling/SoundAlikeSpelling.swift`, added in `165fa676`),
  adapted with their test cases in
  `VoiceIQCore/Tests/VoiceIQCoreTests/OnDeviceTextTests.swift`
- Also, from Hex at `012bdbbe`, rewritten in Swift: the macOS 27.3 posting
  grant in `VoiceIQCore/Sources/InsertionEngine/KeystrokeAccess.swift` and the
  checks that use it (`341046f8`: `src/paste.rs`, `src/paste/macos.rs`,
  `src/desktop/permission_guide.rs`), and the Privacy & Security list name for
  each macOS version (`0744db0d`: `native/permission_guide.m`)
- Also, from Hex at `a2d940e3`, rewritten in Swift: the iPhone shows a
  dictation as recording only once its first audio buffer arrives, and a stop
  before then cancels quietly (`ios/HEXKeyboard/KeyboardLocalDictation.swift`;
  here `DictationCoordinator.audioFlowing`, `iOS/App/Sources/AppModel.swift`);
  and from `9e41970e`, the cellular test on `NWPath` (`usesInterfaceType(.cellular)`,
  `isExpensive`, from `ios/HEXMobile/KeyboardParakeetDownload.swift`) in
  `VoiceIQCore/Sources/LocalModels/CellularDownloadConsent.swift`
- Also, rewritten in Swift: the middle-mouse hold
  (`VoiceIQCore/Sources/HotkeyEngine/MiddleMouseHold.swift` and its use in
  `EventTapEngine.swift`, from `dc0e6e7c`, `src/middle_mouse_dictation.rs`),
  the second ⌘Esc for long dictations
  (`VoiceIQCore/Sources/SessionCoordinator/CancelConfirmation.swift`, from
  `9d6e0990`, `src/dictation/cancel_confirm.rs`), and the pill's return to
  the active Space (`App/Sources/HUD/PillHUDController.swift`, from
  `8c9489b6`, `src/rune_hud/macos.rs`)
- Also, from Hex between `db515bda` and `012bdbbe`, rewritten in Swift:
  rebuilding the meeting system tap when the default output changes or the
  track goes to exact zeros, new tap before old, with the gap written as
  silence (`5704885d`, `4a3e9d49`: `src/meeting/capture.rs`,
  `src/meeting/macos.rs`, `src/meeting/macos/system_audio.rs`) in
  `VoiceIQCore/Sources/MeetingEngine/SystemAudioTap.swift` and
  `SystemTapWatch.swift`; never following an output-only device as the call
  mic (`657aa0cf`, `src/microphone_activity.rs`) and a browser call ending
  while the Mac is locked (`092a9b33`, `src/meeting/watcher/call_end.rs`) in
  `CallDetector.swift`; the meeting mic mute (`6118eb82`,
  `src/meeting/capture.rs`) in `MicTap.swift`; and the Aside browser's
  bundle ID (`ae1cdf71`, `src/meeting/detection.rs`) in `CallApps.swift`;
  and discarding a meeting while it records, after an inline confirmation
  (`01e5209b`, `src/rune_ui/meeting_capsules.rs` and `panel.rs`), in
  `MeetingEngine.swift` and `App/Sources/HUD/MeetingPillContent.swift`
- Also, from Hex at `01e5209b` and `4a3e9d49` (`src/rune_ui/list_detail.rs`,
  `src/rune_ui/meeting_capsules/panel.rs`), rewritten in Swift for VoiceiQ's
  Meetings window: Rename in the meeting's `…` menu, the prompt that Copy
  prompt for an AI agent writes (`AgentAPI.meetingPrompt`, pointing at
  VoiceiQ's MCP tools instead of Hex's CLI), and the warning on a call whose
  system audio was not heard (`MeetingEngine/SilentSystemAudio.swift`,
  which checks the saved track instead of reading the permission)
- Also, from Hex at `012bdbbe`, rewritten in Swift: the writing-Off tidy-up
  (`VoiceIQCore/Sources/FormattingPipeline/TidyStyle.swift`,
  `TidyText.swift` and `SpokenMarks.swift`, from `src/dictation/style.rs`,
  `style/spacing.rs`, `style/notes.rs`, `filler_words.rs`,
  `spoken_formatting.rs` and `spoken_symbols.rs`), and spoken email
  addresses (`SpokenAddresses.swift`, from
  `ios/HEXShared/Formatting/SpokenCleanupRules.swift`), adapted with Hex's
  test cases in `VoiceIQCore/Tests/VoiceIQCoreTests/TidyTests.swift`
- Also, from Hex at `a0f0a858` and `e27726790`, rewritten in Swift as rules
  with no model: the disfluencies the tidy-up removes and the words it keeps
  (`VoiceIQCore/Sources/FormattingPipeline/SpokenDisfluencies.swift`, from
  `ios/HEXShared/Formatting/CleanupGuard.swift` and its port
  `src/dictation/cleanup/guard.rs`, with `guard/context.rs` and the cases in
  `guard_tests.rs`)
- Also, from Hex at `f1c772c9`, rewritten in Swift: reading part of a
  meeting by time into it, keeping the turns that overlap the range whole and
  refusing a start that is not before the end (`OffsetRange` and
  `parse_offset` in `src/meeting/query.rs`), in
  `VoiceIQCore/Sources/MeetingEngine/TranscriptRange.swift` and `get_meeting`
- Also, from Hex at `ee9b069a`, rewritten in Swift: rewriting a meeting's
  Markdown file only while it still matches the hash of what the app last
  wrote, so the user's own edits are never overwritten
  (`src/meeting/notes_file.rs`, `src/meeting/write/markdown.rs`), in
  `VoiceIQCore/Sources/MeetingEngine/MeetingMarkdownFiles.swift`
- Also, from Hex at `b67dd262`, rewritten in Swift for the meetings
  evaluator only (no app code): the offline meeting pass's pause-cut
  chunks, word seams, quiet-microphone raise and echo suppression
  (`eval/meetings/Sources/LocalMeetingsEval/HexStyle.swift`, from
  `src/meeting/transcript.rs`, `src/meeting/chunk_level.rs`,
  `src/meeting/echo.rs` and `src/transcription/pause_segmenter.rs`)
- Also, from Hex at `e45e2a34`, rewritten in Swift: the list of file-promise
  pasteboard types the clipboard backup does not read
  (`FILE_PROMISE_FLAVORS` in `src/paste/macos.rs`), in
  `VoiceIQCore/Sources/InsertionEngine/PasteInserter.swift`
- Also, from Hex at `b494462ca`, rewritten in Swift: offering the pasted
  text lazily through a pasteboard data provider, restoring the clipboard
  only after the target reads it, and leaving the text on the clipboard as
  plain data when nothing reads it within 2 s (`src/paste/macos/promise.rs`
  and `src/paste/macos.rs`), in
  `VoiceIQCore/Sources/InsertionEngine/PasteInserter.swift`
- Also, from Hex at `37959a415`, rewritten in Swift: reading a picked file
  through `NSFileCoordinator`, off the main actor, so a file on a remote file
  provider is fetched first (`ios/HEXMobile/HexWords/HexInbox.swift`), in the
  Granola import (`VoiceIQCore/Sources/MeetingEngine/GranolaImport.swift`) and
  the iPhone Dictionary CSV import (`iOS/App/Sources/Views/DictionaryView.swift`)
- `AudioCaptureEngine` follows Hex `1edde116` in padding Bluetooth input
  gaps through 500 ms with silence.
- License: MIT

```
MIT License

Copyright (c) 2026 Christopher Langton

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Hex (iOS typing keyboard)

- Files: everything under `iOS/Keyboard/Hex` (letters and number layers,
  suggestion bar, auto-correction, slide to type, emoji panel, trackpad
  cursor, the English typing model `en.hextm`, its spellings
  `en.spellings` and its names list `en.names`), copied unchanged by
  `scripts/sync-hex-keyboard.sh` except for the patches in
  `iOS/Keyboard/Hex/patches`. The commit is in `iOS/Keyboard/Hex/UPSTREAM`
  (`49feaee9`, 2026-12-12). `iOS/Keyboard/Hex/App/CleanupV3Archive.swift`
  (`ios/HEXMobile/CleanupV3/CleanupV3Archive.swift`, the safe unzip) is
  compiled into the app only.
- `iOS/Keyboard/Tests/RealThumbGateTests.swift` and `NeuralTypeaheadTests.swift`
  adapt Hex's tests of the same names and cases from `SwipeDecoderTests`,
  `TypingPolicyH1Tests`, `AutocorrectEngineTests` and `KeyboardLayoutTests`
  in `ios/HEXMobileTests` at the same commit.
- Also `iOS/App/Sources/Support/TypingModelDownload.swift`, adapted from Hex's
  `ios/HEXMobile/TypingLMDownload.swift` (`a70b93f1`): the typing model's
  pinned download, checks, unpacking, compiling and completion marker.
- Source: [anomalyco/hex](https://github.com/anomalyco/hex)
  (`ios/HEXShared/FullKeyboard`, `ios/HEXKeyboard`), MIT, the licence above;
  its text is also in `iOS/Keyboard/Hex/LICENSE`.
- Data inside it, per Hex's `ios/docs/acknowledgements.md`: `en.hextm` is
  built from Google Books Ngram (CC BY 3.0), SCOWL (including its names,
  days and places lists) and WordNet (permissive licences) and Hex's own word
  list (MIT). Words newer than the books and their spellings in `en.hextm` and
  `en.spellings` ("ChatGPT", "TikTok") come from the Leipzig Corpora
  Collection's English news downloads for 2023 to 2025
  (https://wortschatz.uni-leipzig.de/en/download/English), Leipzig University and
  the Saxon Academy of Sciences and Humanities in Leipzig (D. Goldhahn,
  T. Eckart and U. Quasthoff, LREC 2012), CC BY 4.0
  (https://creativecommons.org/licenses/by/4.0/); only word counts, how many
  sites use each word, and spellings are kept. `en.names` (how often the books
  write each English name with a capital) comes from Google Books Ngram
  Viewer, version 3 (2020-02-17), by Google and the Google Books Ngram
  contributors, CC BY 3.0
  (https://creativecommons.org/licenses/by/3.0/). `never-suggest.tsv` is curated
  from LDNOOBW (CC BY 4.0); `Emoji/emoji-index-en.txt` is built from
  Unicode's emoji-test.txt and CLDR (Unicode License v3, text in
  `iOS/Keyboard/Hex/FullKeyboard/Emoji/LICENSE-Unicode.txt`).
- No GPL code. Hex's other languages' word models and emoji indexes are not
  included (the Spanish model is MPL 1.1).
- Not in the app: Smart context autocorrect's typing model, HexTypingLM-38M v1
  (`HexTypingLM-38M-v1-fp16.zip`, release `ios-typing-lm-v1` of
  anomalyco/hex), which the app downloads from GitHub onto the iPhone. Trained
  from scratch by Hex on FineWeb, FineWeb-Edu and FineWeb-2 (Hugging Face,
  ODC-By 1.0), OpenAssistant oasst1 and oasst2 and Cohere's Aya dataset
  (Apache-2.0); no base or teacher model. Its `metadata.json` gives its licence
  as "ODC-By-1.0 / Apache-2.0 clean-room (see LICENSES.md)", and
  `LICENSES.md` in the zip lists every source. The weights carry no licence
  text of their own beyond that; the release is part of Hex's MIT
  repository.

### FluidVoice (on-device meetings design)

- The on-device meeting path (`LocalMeetingJob`, and `LocalMeetingTranscriber`
  until 0.7.18, when meetings moved to the cloud only) follows FluidMeet's design: the meeting is transcribed after it ends by a
  Fluid Speech model, speakers are separated by a diarization model, and the
  two are joined by time.
- Source: [altic-dev/FluidVoice](https://github.com/altic-dev/FluidVoice)
  (`Sources/Fluid/Services/Meeting/`), GPLv3. VoiceiQ includes no FluidVoice
  source code; the design was reimplemented on FluidAudio.

### Voice Arena AMEND (dictation eval judge prompt)

- `eval/hard-audio/judge.py` adapts the AMEND v1 judge prompt and its text
  normalisation, with an added question about form. Eval tooling only; nothing
  from it ships in the app.
- Source: [VoiceArenaAI/AMEND](https://github.com/VoiceArenaAI/AMEND),
  Apache-2.0.

### Transcripted (calendar matching, meeting summaries, transcript playback and shortcut labels)

- Voiceprint comparison adapts the Accelerate dot product from
  [r3dbars/transcripted, 8e4e55de](https://github.com/r3dbars/transcripted/commit/8e4e55de).
- Mac shortcut labels follow `98820fba`, `098b47dd` and `ada497b5`,
  using Sauce for the active layout and keeping physical key codes.
- Mac timestamp playback follows `b5e4c284`, `7a9d4519` and `8fd56fda`,
  implemented with VoiceiQ's selectable text view and recording player.
- Review voices follows the people-first list and samples in
  [r3dbars/transcripted](https://github.com/r3dbars/transcripted) at
  `0dde4f53`, `9322daec` and `95440906`. VoiceiQ edits meeting labels directly.
- Summary length and model credit follow [r3dbars/transcripted, ba02d6cc](https://github.com/r3dbars/transcripted/commit/ba02d6cc).

- `CalendarMeetings.pick` adapts the rule against matching a call to a
  different service's event from [r3dbars/transcripted](https://github.com/r3dbars/transcripted/commit/a00353e3).
- Copyright (c) 2026 r3dbars. The MIT License text under Hex above applies.

### Blurt (AssemblyAI key check, User-Agent, media playback, output script)

- The output script choice follows `334090d`. `PromptV1.romanScriptRule`
  adapts the GEPA rule in `Sources/BlurtAssemblyAI/CleanupInstruction.swift`
  at `2c08bae`. The MIT License text under Hex above applies.
- `AssemblyAIClient.keyCheck` adapts which statuses reject an API key
  (`Sources/AssemblyAI/APIKeyValidator.swift`), and `AssemblyAIClient.userAgent`
  follows its User-Agent (`Sources/BlurtAssemblyAI/UserAgent.swift`).
- `SurroundingText.isOpening` follows its rule that `#` opens only at the
  start of a word, so "C#" is not taken for a hashtag
  (`Sources/BlurtEngine/Injection/InsertionSeparator.swift`, at `a1a7b35`).
- `MicrophoneAccess.pressBlocker` follows its refusal of a press while the
  microphone is denied (`43f6b51`, "Route a denied microphone to setup"). The
  behaviour only; no code was used.
- `MediaPause` adapts the bounded wait for playback on quit from `c204494`.
  The MIT License text under Hex above applies.
- Source: [AssemblyAI/blurt](https://github.com/AssemblyAI/blurt) at
  `264d0ccb`, MIT License, Copyright (c) 2026 Alex Kroman.

## Behaviour studied, no code used

### FluidVoice (dictation and meetings behaviours)

Helium call detection follows the behaviour described for `39b49777`.
Only the browser's bundle ID was needed.

[altic-dev/FluidVoice](https://github.com/altic-dev/FluidVoice) is GPL-3.0,
so under the clean-room rule in `CONTRIBUTING.md` none of its code is copied,
translated or paraphrased here. VoiceiQ reimplemented these behaviours, seen
at `87fbef8b`, from a written description: no paste when focus is on a
control that takes no text, waking any Electron app's accessibility,
ignoring the dictation key at the lock screen, F13–F19 as keys of their own,
dictionary spellings in meeting transcripts, a 30-minute quiet time after
dismissing a call offer, VoiceOver announcements for the pill, ⌘C in
History, reading a field back after a paste to catch a ⌘V that missed
(`PasteCheck.swift`), and stopping a detected call's recording after a
countdown once the call ends (`MeetingEngine.watchForCallEnd`).

## Trademarks

"AssemblyAI" is a trademark of AssemblyAI, Inc. "Google" and "Gemini" are
trademarks of Google LLC, "OpenAI" of OpenAI, "ElevenLabs" of ElevenLabs,
and "Claude" of Anthropic, PBC; Cost Analysis names the last four only to
label spend from when they were providers. No endorsement is implied. The app icon and menu bar glyph are
original works. "Cohere" is a trademark of Cohere Inc., and "FluidVoice" is
Altic's product name; the model credits above are attribution, not endorsement.

## Hex

The Mac mic key handling adapts the session tap approach in [Hex](https://github.com/anomalyco/hex/tree/62a60e0c/src/suppression).

MIT License

Copyright (c) 2026 Christopher Langton

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
