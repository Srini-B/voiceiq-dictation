# Saved-data fixtures: today's code reads what past releases wrote

**When:** 2026-12-03. Branch `saved-data-fixtures`, cut from origin/main at 7d6aaebc.

**Why:** the readers for saved data drop what they can't decode without a word. `SessionMeta.read` returns `try?`, so a dictation that stops decoding is missing from History. `MeetingStore.list`, `MeetingSync.meeting(from:)` and `DictionaryStore.entries` skip in the same way, and the trigger and shortcuts fall back to their defaults. A change to any of these Codable types could wipe users' history or meetings, and no test would fail.

**Credit:** the idea comes from Blurt acde83c, "Test that today's code reads what past releases saved" (github.com/AssemblyAI/blurt, MIT). We took only the idea: frozen samples in folders named for the release that wrote them, read through today's stores. No Blurt code was copied or adapted, so THIRD_PARTY_NOTICES.md is unchanged.

**What changed:**
- `VoiceIQCore/Tests/VoiceIQCoreTests/SavedData/<tag>/`: one folder per release whose format still matters, holding only what differs:
  - `v0.2.0/dictation/meta.json`: the oldest dictation still read. Jot's data folder still moves over (`FileLayout`). It has no `steps` and no `keptDraft`.
  - `v0.5.4/meeting/meta.json` and `transcript.json`: the first tagged meeting shape.
  - `v0.5.4/defaults/`:
    - `dictionaryEntries.json`: the oldest Dictionary still read. Jot's `com.ammaar.jot` defaults are not migrated.
    - `dictationTrigger.json`: a left-side ⌃⌥ combo.
    - `shortcut.pasteLastTranscript.json` and `shortcut.meetingToggle.json`.
  - `v0.7.10/dictation/meta.json`: `steps` with `live` and `handoff`, both removed in v0.7.12.
  - `v0.7.10/synced-meeting.json`: the first iCloud meeting payload, before it was compressed. It has no `folderIDs`, and its screen names carry `talkStart` and `talkSeconds`, both removed since.
  - `v0.7.16/defaults/dictationTrigger.json`: the middle mouse button.
  - `v0.7.18/meeting/meta.json` and `transcript.json`:
    - `waitsForGemini`, renamed `waitsForService` in v0.8.0.
    - A failed status, a user title and a calendar event.
    - Screen names with `remote` and `probablyMerged`.
    - An edited turn with its `savedID`.
  - `v0.9.0/dictation/meta.json`: `keptDraft`.
- Fixtures were generated, not typed. Each tag's Codable types were copied out of `git show <tag>:<file>` and compiled with swiftc 6.2.1 on Linux. Each sample was then encoded with that release's store encoder settings:
  - Dictation `meta.json`: pretty-printed, sorted keys, ISO 8601 dates.
  - Meeting files: pretty-printed with sorted keys, default dates.
  - Dictionary, trigger, shortcuts and the sync payload: a plain `JSONEncoder`.
- The generator is a scratch script, `.amp/in/orb-backup/saved-data/generate.sh` with `extract.py`, and is not committed.
- `SavedDataCompatibilityTests.swift`: nine tests. Each reads a fixture through the app's own reader:
  - `SessionMeta.read(from:)`.
  - `MeetingStore.list()` and `loadTranscript(id:)`.
  - `MeetingSync.meeting(from:)`, on a CKRecord holding the lzfse payload.
  - `DictionaryStore().entries()`, which must also leave no backup behind.
  - `SettingsStore().dictationTrigger`.
  - `ShortcutStore.shortcut(for:)`.

  Each test checks the fields: transcript text, timestamps, status, title, source, speakers and names, transcript turns, notes and chat, the Dictionary terms and their sources, and the trigger and shortcut values. None of those values is a default, so a silent fallback fails.
- `Package.swift`: the test target copies `SavedData` as a resource, next to `Fixtures`.
- `docs/design/architecture.md` §8: how to add a fixture when a release changes a saved format.

**Verification (Linux orb):**
- `swift build` fails at the first target: `VoiceIQObjC.h` needs `Foundation/Foundation.h`. So the package and its tests can't build on Linux.
- `swiftc -parse` passes on the new test file and on `Package.swift`. `swift package dump-package` lists both resource folders.
- Scratch harness `.amp/in/orb-backup/saved-data/verify.sh` with `main.swift` makes the same 77 checks and passes all of them. It compiles today's model files from the worktree:
  - `SessionMeta.swift`, `MeetingModels.swift`, `DictionaryStore.swift`, `DictationTrigger.swift`, `ShortcutSpec.swift`, `HotkeyKey.swift` and `ShortcutStore.swift`, each whole.
  - `SyncedMeeting`, `ScreenNames`, `MeetingChatTurn` and `CalendarMeetings.Event`, extracted from their files.
  - Meetings go through the plain `JSONDecoder` that `MeetingStore.load` and `MeetingSync` use. The lzfse step is skipped.
- Break check, each change made in the worktree and then reverted (log in `.amp/in/orb-backup/saved-data/break-check.log`):
  - `SessionMeta.errorCode` made required: all three dictation checks failed.
  - `MeetingMeta.userTitle` made required: the v0.5.4 meeting and the v0.7.10 synced meeting failed with `keyNotFound(userTitle)`.
  - `DictionaryEntry`'s `learnedFrom` key renamed: the Dictionary check failed with learnedFrom nil.
- Not run: the XCTest suite on macOS (`swift test --package-path VoiceIQCore --filter SavedData`). It needs the Mac mini.

**Found, not fixed:** a v0.7.18 meeting saved as waiting for Gemini still decodes. But its `waitsForGemini` key has been ignored since v0.8.0, so the meeting shows as failed instead of waiting. It no longer resumes on its own, and Retry redoes the whole transcription instead of only the notes. This looks deliberate, since Gemini was removed in 1f5b098e, so the test doesn't assert on it either way.

**Not covered:**
- The untagged 0.4.x VoiceiQ builds, which wrote under `io.blue.voiceiq` before v0.5.4: Dictionary entries without `updatedAt`, and the bare `hotkeyKey` trigger.
- Meeting `notes.json` and `chat.json` on disk. Their shapes appear only inside the synced-meeting payload.
