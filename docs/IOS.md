# VoiceiQ for iOS

A full QWERTY keyboard with VoiceiQ dictation on one tap and a cursor control
panel. The keyboard never records or calls a model. It sends
commands to the VoiceiQ app, which records, transcribes, and hands the text
back. For [on-device transcription](ON_DEVICE.md), select TinyASR and download a pack in Settings › Dictation. The app uses the same pack for the keyboard and, if enabled separately, for room recordings in Notes. For cloud transcription, Writer, summaries and chat, approve an AssemblyAI or Gemini key in Settings › Provider keys. This also authorizes retries of saved cloud recordings.

Turn off **Settings › Dictation › Writer cleanup for dictation** in the app to use the transcript with your Dictionary in both the app and keyboard. The app handles the keyboard's recordings, so there is no second keyboard switch. This choice stays on the device and does not change meetings.

When replacing a key, tap **Cancel** to return to the saved key. If the provider rejects the replacement, the saved key’s controls return automatically. If approval fails, tap **Review and use** to try again.

**Agree and use** selects the provider once the key is usable. The selection
syncs through iCloud. Consent applies only to this device.
This applies to a new key and a key synced from another device. Declining,
losing the synced key before agreeing, or failing to save the key leaves the
previous selection alone. Replacing an already approved key does not switch
providers.

## Targets

| Target | Contents |
| --- | --- |
| `VoiceIQiOS` | App: onboarding, keys, settings, history, notes (meetings), background voice session |
| `VoiceIQKeyboard` | Keyboard extension (`RequestsOpenAccess`), links `VoiceIQBridge` only; Hex's typing keyboard (`iOS/Keyboard/Hex`) |
| `VoiceIQLiveActivity` | Dynamic Island and lock-screen Live Activity |

All three share one App Group. Bundle IDs, the App Group and profile names
are in `project.yml`. The app declares
`UIBackgroundModes: audio` and `NSSupportsLiveActivities`, and handles the
`voiceiq://` scheme. Minimum iOS is 18. Every iOS target builds in the Swift 6
language mode.

`VoiceIQCore` builds for iOS and macOS. Files that need AppKit, Accessibility,
event taps, ScreenCaptureKit or Core Audio HAL are wrapped in `#if os(macOS)`.
iOS gets small stand-ins where the shared coordinator expects a type:
`SessionCoordinator/PlatformStubs+iOS.swift` (no screen context, no password
field) and `MeetingEngine/MeetingCapture+iOS.swift` (an `AVAudioEngine` mic
tap, an empty system-audio file, no call detection). `VoiceIQBridge` is a
second, extension-safe library in the same package.

## How a dictation works

```
Keyboard ──command + Darwin ping──▶ App Group ──▶ App (background audio)
   ▲                                                   │ DictationCoordinator
   └──────snapshot + Darwin ping ◀── App Group ◀───────┘ → AssemblyAI
```

`VoiceIQBridge` defines the protocol:

- `KeyboardCommand` (`start`, `stop`, `cancel`), written only by the keyboard.
  `start` and `stop` carry the field the keyboard is in (`FieldIdentity`).
- `SessionSnapshot` (`off`, `warm`, `starting`, `recording`, `processing`,
  plus the last `Delivery` and `Notice`, and the field a dictation in
  progress is for), written only by the app.
- `ActivityRequest` (`stopDictation`, `cancelDictation`, `copyResult`,
  `endSession`, `stopMeeting`), written only by the Live Activity buttons.
- `actionField`, the input session already on screen when an Action button
  recording began, written only by the keyboard.
- A heartbeat the app writes every second while a session is up.

Every key has one writer, so nothing is locked. Darwin notifications
(`io.blue.voiceiq.bridge.command`, `…state`) carry no data. They only mean
"reread the App Group". Both sides also reread on their own lifecycle events,
because pings are dropped while a process is suspended.

### Starting, then recording

A dictation reads as recording only once audio flows. Starting the audio
engine is not that moment: on a Bluetooth route the first buffer can come
seconds later. Until `AudioCaptureEngine` delivers its first non-empty buffer
(`AudioCapturing.onFirstAudio`, `DictationCoordinator.audioFlowing`), the app
publishes `starting`: the keyboard's mic bar shows "Starting…" with a spinner
and the Live Activity shows "Starting…". Then it publishes `recording`, and the
recording strip, its timer and the Live Activity's "Listening" begin. Stop
during `starting` (the keyboard's mic bar, the Live Activity's Stop) cancels the
start quietly, since there is nothing to transcribe. Adapted from Hex
(`a2d940e3`, MIT). The Mac is unchanged.

### Mic tap

1. The keyboard resolves the host app ([Returning to the app](#returning-to-the-app)),
   writes a `start` command and pings.
2. If the heartbeat is fresh (under 3 s), the app is running. The keyboard waits
   up to 0.7 s for the app to acknowledge the command. The app starts recording
   from the background. No app switch. The app acknowledges only when it can
   start in place (`AppModel.canStartInPlace`): it is in the foreground, or the
   session holds the mic open, so it can record from the background,
   and no background start has failed since the app was last opened.
3. Otherwise, or without an acknowledgement, the keyboard opens
   `voiceiq://keyboard/start?cmd=<id>&host=<bundle id>`. The app starts the
   background session in the foreground (iOS refuses to activate audio from the
   background), starts the dictation, waits until the mic is live (0.6 s at
   most), and sends the user back to the host app. When it can't, it shows
   "Swipe right along the bottom edge to go back".
4. Stop sends `stop` with the field the keyboard is in. The app transcribes,
   writes a `Delivery`, and pings. The delivery stays pending until a keyboard
   types it. [Where the text lands](#where-the-text-lands) has the rules.
5. If the heartbeat stops while the snapshot says `recording` or `processing`,
   iOS suspended or ended the app mid-dictation. The keyboard keeps the
   spinner and shows "Open VoiceiQ to finish"
   (`KeyboardModel.needsAppToFinish`). A tap opens `BridgeURL.app`. A suspended
   app resumes the dictation. An ended app recovers the saved recording at
   launch and offers the text through Paste last
   (`VoiceSession.orphan`, `AppModel.deliverRecovered`), when the app ended
   less than an hour ago. When a new dictation began before the recovery
   finished, the recovered text stays in History and does not replace the
   new result. The session log records each dictation's processing
   time and whether the app was in the foreground ("processed in 94.2s
   (background)"), and when the app was opened during processing.

The keyboard's decisions go to `SharedStore.keyboardLog`, shown under
"Keyboard" in Settings › Advanced › Session log. Every line of that log, the
app's and the keyboard's, starts with the date and time
(`SharedStore.logStamp`, "2026-10-22 06:52:04", device time zone).

### Where the text lands

A dictation records in the app, so it keeps recording while the keyboard is
dismissed, while another app is in front, and while the user scrolls. The
text then has to find its field again.

The destination of a result (`Delivery.destination`) is the field where Stop
was tapped in a keyboard. When the dictation was stopped from outside a
keyboard (the Live Activity, the Action button, a call), the destination is
the field where Dictate was tapped. A result with a destination stays pending
for one hour (`Delivery.pendingWindow`). The app never copies it to the
clipboard unasked: the clipboard may hold what the user went to fetch.

iOS gives a keyboard no identity for a text field.
`UITextDocumentProxy.documentIdentifier` names one input session: the same
field reports a new identifier after the keyboard was dismissed, after another
field had focus, and after the app was left and reopened. So the keyboard
describes a field (`FieldIdentity`) by three things: the host app, the
session identifier, and a fingerprint of the text around the cursor
(`Draft.fingerprint`, an FNV-1a hash, nil for an empty field). For the
writing model, Dictate and Stop also carry the text around the cursor in a
prose field (`KeyboardCommand.surroundingText`: up to 300 characters before
and 100 after, nothing from code, number or address fields); it stays in the
App Group's command list until a later command drops it (commands older than
30 s go when the next one is sent; at most 8 are kept).

`Delivery.route` binds each live dictation to the input session at Stop,
even when the keyboard declined the draft. The recording owns its field,
stop time and writing context. A later recording can't redirect it.
If a selection is active, leave it alone and offer Paste last. After a
change of input session, matching text or another empty chat isn't enough
to type the result automatically.

The rule holds even for results from an older build. A recovery after an
app restart has no automatic target: the previous process might already
have typed a draft. After two stable reads of a different field, the strip
shows “Dictation ready. Paste last puts it here.” A draft already typed
elsewhere is never followed by another automatic copy.

A keyboard that is in no field does nothing with a result. iOS can leave a
dismissed keyboard polling with its view still in a window, and its text
connection then reaches nothing. `deliverIfNeeded` returns while
`documentIdentifier` is nil and logs "result held: this keyboard is in no
field" once.

Paste last types the latest spoken result in the field on screen and marks
it handled only if it is the pending delivery. When an older result arrives
last, even a restarted keyboard offers that one through History instead.
A result is typed once: the keyboard that types it writes
`insertedDeliveryID` and pings the app (`io.blue.voiceiq.bridge.inserted`).
After one hour the keyboard no longer types or offers the result unasked.
Paste last and History still have it.

While it polls, the keyboard asks the host resolver for a
missing app name at most three times per session
(`KeyboardModel.hostRetryLimit`). A tap on Dictate or Stop always asks.

Only the keyboard instance on screen may type: iOS can keep an earlier
instance alive in the same process, still polling, with a text connection
that reaches no field. The keyboard inserts with
`textDocumentProxy.insertText` and adds a space when the text would run into
the previous word.

One delivery fits in the shared snapshot. Every result waits for the
previous receipt for up to 2.5 s. When replies arrive out of order,
`newerResult` keeps Paste last on the most recently spoken result. Each
dictation stays in History. When the earlier result still waited for its field,
the keyboard shows "Previous dictation is in History" and the session log
records "a waiting result was replaced; it is in History".

The fingerprint in `Delivery.destination.draft` is needed only while the
result is pending. Once a keyboard typed the result, the app copied it, or
the hour passed, the app writes the result back without the fingerprint
(`Delivery.forgettingDraft`, `VoiceSession.resultSettled`). The app does the
same at launch.

For an Action button recording, a VoiceiQ keyboard already in a prose
field can identify that session by the recording's start time
(`SharedStore.noteActionField`). A keyboard Stop takes precedence. With
no destination, the app copies the result after two seconds unless the user
already pasted it. A keyboard opened later never types it unasked.

Settings › Privacy has
the same "Keep dictations" picker as the Mac (`transcriptRetentionDays`);
`AppModel` runs `RetentionPolicy.purge()` on launch.

#### The transcript as a draft

**On in every prose field of every app (2026-12-01; `activities/2026-12-01-iphone-drafts-everywhere.md`).** No app list: the keyboard checks every swap against what the host itself reports and repairs it (`DraftCheck`), and stops typing drafts only where they failed (`DraftPlaces`). The first swap committed the draft, deleted it key by key and typed the written text. In Messages, after one dictation and typed text, the second dictation's swap left the field holding only the written text, while the keyboard's `documentContextBeforeInput` read exactly the text it expected (52 characters against the field's 27). The swap is now one insert over the marked draft, described below. It was tried in the Simulator, not on a device (`activities/2026-11-28-iphone-draft-swap-by-insert.md`).

What a keyboard can rely on, measured in the iOS 27.0 Simulator in Messages, its search field, the app's Try it field and a Safari textarea:

- The host gets the calls of one run loop turn as one batch and applies its insertions and deletions before its marked-text calls, whatever order they were called in. `unmarkText` then a key in one turn replaces the marked text with the key; `unmarkText` then Delete removes it; `unmarkText` then `setMarkedText` replaces it with the new marked text.
- `insertText` over marked text replaces exactly the marked text and leaves plain text.
- `unmarkText` works when no other call follows in its turn. A wait of 0 ms was enough.
- Delete on marked text removes all of it in the UIKit fields. The Safari textarea lost one character.
- The proxy's text is a copy the keyboard's process edits call by call. It leaves marked text out of `documentContextBeforeInput`, and after a batch the host applied differently it shows a field that isn't there. Messages sent fresh text after Send (`textDidChange`). A tap in the field while text was marked left it marked and sent the keyboard nothing.

For each transcript in the same input session, the keyboard shows an
underlined preview in its strip, including when the field can't hold
marked text. A one-step provider can supply the same words for both
stages. The strip distinguishes a final preview from a checkmark for a
confirmed write. If the field doesn't confirm the write, the keyboard
still shows the final in the original document, then explains what it
couldn't check. It never displays the text in a different input session.
The keyboard implements the shared `TextDraft` flow:

1. The moment the transcript is heard, the app publishes it as
   `SessionSnapshot.draft`, a `Delivery` with the same destination.
2. A keyboard on screen in the destination's input session types it with
   `setMarkedText`, fitted like any result. iOS hosts underline marked
   text. The keyboard then writes the draft's ID to
   `SharedStore.typedDraftID` (writer: keyboard). It types a draft only
   within 0.45 s of its creation (`Delivery.draftWindow`), never over a
   selection, and never into a field that reports text (`hasText`) but
   shows none around the cursor, since an edit there could not be noticed.
   Undo history is cleared when a draft goes in.
3. The app offers a draft for every destination in a keyboard's input
   session. The keyboard types none in a field that is not for prose
   (`fieldTakesProse`), over a selection, for a transcript with a line
   break, in a field that shows no text around a cursor it has, in an input
   session where a draft already failed, or in a place that skips drafts
   (`DraftPlaces`, below). There it writes the draft's ID to
   `SharedStore.declinedDraftID` (writer: keyboard) at once, and the app
   stops waiting. The preview stays while the writer works. The final
   names its offer (`DraftShown.pending`) and goes in once if the field
   still matches. A plain insert clears the old cursor's Undo history
   before touching the field and checks the host response without trying
   to repair or replay the insert. If the field hides its text, do not
   probe by moving the cursor, claim confirmation or enable Undo. If a
   refused insert leaves the cursor before visible text at the very start,
   a backward probe moves nothing and must not be followed by a step right.

   Before a new draft (not one joined to a held draft) the keyboard confirms
   its copy of the field (`DraftCopyCheck`, run by `DraftChecker`; round 8,
   `scripts/draft-probe/round8.py`). It moves the cursor one step the copy
   says will change the field (-1, or +1 where the copy has nothing before
   the cursor), alone in a turn, and waits up to 250 ms for a push equal to
   the copy so moved; a push that repeats the state before the move does not
   count. The move back waits for its own push too, up to 250 ms: Safari
   applied it after the draft's marked text when the draft followed at once.
   Over a selection the keyboard can see, no draft is typed and the cursor
   is never moved. Known gap: a selection Safari makes with its edit menu
   never reaches the keyboard, so the move collapses it and the written
   text goes in after the selected word. Measured 2026-12-04: every push
   and every stored document state, public or private, reads the same with
   that selection as with the caret at the end, and only a move collapses
   it. Not moving would reopen the stale caret below, so it stays.
   A push of another state means the copy was stale (an in-app web
   view whose page set the caret by script): the cursor goes back and the
   copy is confirmed once more from that state. A stale push that shows the
   cursor at an end, where the move may not have happened, ends it without
   moving back. An empty copy needs no move. Unconfirmed, the draft is
   declined as above and the place learns nothing. Keys, results and drafts
   wait meanwhile. Fresh hosts pushed the move within 6 to 47 ms (median).
   Otherwise the app waits up to
   0.6 s (`Delivery.draftWait`) for `typedDraftID` or `declinedDraftID`,
   polling every 20 ms, then withdraws the draft from the snapshot. Without the ID, the written text
   comes as a plain result that still names the draft, in the dictation's
   insert turn (`DraftShown.pending`): a keyboard whose report was late
   swaps its draft, and a different session only offers the result.
4. The written text comes as a delivery with `replacesDraft` set to the
   draft's ID. The keyboard inserts it with one `insertText`, the only
   call of that turn, which takes the place of the marked draft and of
   nothing else (`KeyboardDraft.replace`). It does so only while the field
   still looks as the draft left it (`KeyboardDraft.isInPlace`): the field
   has text, nothing is selected, and the text around the cursor is the
   text that was there, with or without the draft. Otherwise the draft
   stays as heard, and the session log says why. The keyboard never presses
   Delete on a draft.

   After every write that ends a draft (the swap, and a draft kept as heard
   with an insert or with `unmarkText`) and while the keyboard is still in
   that field, a check runs before anything else is written there
   (`DraftCheck`, a value type; `DraftChecker` makes its writes, each alone
   in a run loop turn, and feeds it the context the host pushes, read in
   `textDidChange`, where it equals the pushed state). Keys typed meanwhile
   wait and go in after it, in order (`EditController.holdsEdits`); so do
   results and new drafts.

   - Refused: within 50 ms of an insert the host pushes the text before the
     cursor not grown and the text after it unchanged. The private
     `markedText` on the proxy never starts a recovery alone, since a false
     refusal would type the text twice. It only holds a nudge or a recovery
     off: still marked at 50 ms with no push, the check waits for the
     refusal's push without a nudge, and a push that could also be the
     accepted text cut at a sentence recovers only with the draft still
     marked. A copy that reads like a refusal with no marked text stops the
     check with nothing written. A field that reports from the sentence's
     start does that for an accepted repeat of a short sentence (`Ok.` after
     `Ok.`, `好.` after `好.`, any script): text and cursor are right, but
     Undo and learning skip that dictation, and drafts end for the input
     session. A draft kept with `unmarkText` gets
     no refusal test, since that call is not refused as an insert is and the
     recovery would type the draft again. The keyboard sends `setMarkedText("")`, then
     `unmarkText`, then the text as a plain insert, each alone in a turn, and
     reads the field back with a nudge. If the plain insert went in, that is
     the end (`refusedAndRecovered`). If the field refused that too, it holds
     exactly what it held before the dictation (`refused`); the keyboard
     reports the refusal and points to the written text in History.
   - After the clearing or a refusal's plain insert, a report that fits
     both the text before and the written text (cut at a sentence, a word
     or a window), ends the check
     (`stopped`), not `refused`: a host may have cut its report back to it
     (at a sentence, a word or a window), so `Ok.` after `Ok.` may have gone
     in, and "Paste last has it" would double it.
   - A check owes the field the moves it made: a -1 from the start of the
     text moves nothing, so no +1 follows. The start is known from a report
     with nothing before the cursor, or from an empty copy where the field
     may hold nothing before it; an empty copy after Deletes in a windowed
     field still owes the +1; a check
     ended by the keyboard being dismissed makes the move that puts the
     cursor back first (`FieldCheck.owedMove`), while the connection still
     reaches the field; a check whose keyboard moved to another field ends
     at once, so keys typed there are not held for it. A native text view's
     -1 from after an emoji splits the UTF-16 pair of its last scalar (a
     skin tone, a ZWJ family member, a flag's second letter) and reports
     each half as U+FFFD; both checks join the halves back
     (`DraftCheck.joined`). A result for the same field waits while the
     held draft's keep is checked, and is marked typed only when it goes in.
   - Otherwise a nudge: the cursor one back, then one forward, each alone in
     a turn. Quiet time is never evidence: a host may push back only the
     keyboard's own copy (Safari's first push after a move; after 100
     Deletes in a page field whose script rewrites its value, an empty
     push, with the page's true state about 100 ms later). So the forward
     step waits for a push that shows the cursor one cluster or one scalar
     back (up to 300 ms), and the verdict comes from that push, or from a
     later push with the cursor back in the same state. A push that shows a
     state the keyboard's copy cannot show (the stray draft after the
     cursor) also counts. Pushes the copy explains, empty ones where the
     field must hold text, a one-back push after the forward step, and a
     late push of the state before the last move or before a batch of
     Deletes all landed are passed over. If the written text
     ends before the cursor and the field's own text after it, the swap was
     clean. If the draft's text (compared case aside, for fields that
     upper-case) sits right after the cursor, the host had made the draft
     plain and the insert landed beside it: the keyboard moves past it by
     its grapheme clusters, checks the new position with a nudge (a move
     past the end is ignored silently), and deletes it in batches of at
     most 100 Deletes and at most one per remaining cluster, each followed
     by a nudge whose push says how much is left, since one Delete removes
     what the host chooses (Safari: one scalar of a Tamil cluster) and
     hosts report 100 to 300 characters around the cursor (`repaired`). A
     draft kept with `unmarkText` in such a field leaves the cursor before
     it; the keyboard moves past it.
   - No push that answers within 300 ms of the forward step
     (`unconfirmed`, never `clean`): nothing more is written, nothing is
     learned about the place, no more drafts are typed in that input
     session, and Undo and learning are disabled for this write. If
     Deletes had already gone in, part of the transcript may be left, and
     the notice line says "Part of what you said may still be in the
     field".
     Known cost: in a Safari textarea about 3 of 26 checks ended this way,
     each after about 660 ms. In each, Safari sent only the stale echo
     after the back step; the push showing the cursor one back arrived only
     6 to 16 ms after the forward step was sent, so it could not answer.
     The 300 ms wait is kept: those swaps were exact, but nothing proved it.
   - Anything else (the user moved the cursor, text changed around it, the
     field is gone): the keyboard writes nothing more, and the field keeps
     what it has (`stopped`). The place learns nothing, but no more drafts
     are typed in that input session. Undo and learning of the dictation are not
     recorded: Undo would delete other text, and learning would read the
     difference as the user's edit.
   - A host may report a stale caret: an in-app web view whose page moves
     the caret by script on focus still tells the keyboard the caret is at
     the end. The check then finds none of the states it expected. Where the
     field shows what the write left with other text around it (the stray
     draft right after the written text, a kept draft right after the
     cursor, or the written text right before it), the check reads that
     text from the field, once, and goes on: the stray draft is taken out.
     A stale copy has the wrong cursor but the right text, so the text
     around must join to the copy's text (or, where a report may be a
     window, one holds the other), and exactly one reading of the field
     may pass; otherwise the check stops. This guards the read from the
     field only. Known limit: the spacing was fitted to the stale caret
     (`Hi  so this is what I wrote.there`), as main's plain insert would be.
     A stale copy can no longer reach a new draft (`DraftCopyCheck`, step
     3); this read remains for a copy that goes stale while a draft is up.

   A repaired or recovered swap shows no notice. A check that stops after
   its Deletes began shows the same notice as above. Keys held during a check
   that ends because the keyboard was dismissed or left the field are
   dropped, not typed into the next field.

   **Places.** Nothing a keyboard can read names a site, a page or one
   field (`activities/2026-12-01-iphone-draft-place.md`), so a place is the
   host's bundle ID and the field's trait signature (`FieldTraits`: the
   public traits but `keyboardAppearance`, and the private
   `_controllerState._textInputTraits._auxMask` where it can be read), and
   one place can cover fields that behave differently. After a refusal, a
   stray draft, or a check that stopped or ended unconfirmed, no more drafts
   are typed in that input session (in memory).
   `SharedStore.draftPlaces` (writer: keyboard, 64 places at most, the
   least recently changed dropped first) keeps each place's last clean swap
   and its failures with their input sessions. A place with a clean swap
   on record never skips drafts, however old the swap: it has shown that it
   covers fields that work, and a failure there costs one repaired draft in
   that input session. A place with no clean swap skips drafts while it has
   failures from at least two input sessions and its last failure is under
   24 hours old; then one draft is tried again. Only a written text
   swapped in records a clean swap: a draft kept as heard records nothing
   clean. A check that stopped or ended unconfirmed records nothing for
   the place. A keyboard cannot tell one page or one field from
   another of the same kind, so on a page whose script rewrites its field,
   each new focus shows one draft that is then repaired. Known gap: a kind
   of field that failed in two input sessions before it ever worked gets
   no drafts for a day (for a browser, on every page).

   Known limit, switching keyboards while a draft is up: on iPhones with
   VoiceiQ's own globe key (`needsInputModeSwitchKey`, Home-button
   iPhones), the globe's touch makes the draft plain before the switch
   (`KeyboardModel.willSwitchKeyboard`; not yet seen on a device). On Face
   ID iPhones the switch comes from the system's globe, which never calls
   the extension, so the draft is kept only from `viewWillDisappear`. From a
   keyboard that first showed during the dictation (after a trip to the app
   and back, or one iOS rebuilt), the field may drop that write, whether
   `unmarkText` or an insert of the draft's own text: Messages and
   Reminders were left with only the text before the draft in 6 of 6 such
   runs, and in 5 of 6 with the insert (iOS 27 Simulator, 2026-12-07,
   #229). One keyboard from start to switch kept the transcript every time.
   Such a keyboard reports the draft to History as possibly not in the
   field ("Couldn't see the text land"), and the written text is in Paste
   last. A keyboard that can't read its field reports the same.

   Known limit, dismissing the keyboard while a draft is up: the field
   keeps the transcript marked until the next input session in that app
   unmarks it (`settleLeftDraft`, as on main). In a page field whose script
   rewrites its value (Safari), the cursor is then left before the
   transcript, not after it (Simulator, 2026-12-02).

   Whenever a draft stays as heard (the field changed, the keyboard moved
   or was dismissed, a key was typed, or no written text
   came within 60 s), the keyboard shows the reason for 4 s, even during
   recording or writing. For example, "Kept as heard: you typed in the field"
   takes the place of the waveform while Cancel, the timer and Done stay visible.
   A keyboard can't style another app's committed text. For overlapping drafts
   it highlights the written part in its own strip for 1.2 s, without selecting
   or rewriting the field. A part that can't yet go into marked text keeps
   its preview until the joint insert. The keyboard lists the draft with the reason
   in `SharedStore.keptDrafts` (writer: keyboard, pinged with
   `DarwinNotifier.Name.keptDraft`); the app, which remembers which
   dictation offered each draft in this process, marks that dictation's
   History row (`KeptDraft`, as on the Mac). History then shows "Kept as
   heard" with the reason, and Copy still has the written text. When the
   field was cleared or changed around the draft (Send empties a Messages
   field) or the keyboard left it, the report says the transcript may be
   gone (`KeptDraftReport.draftInField`, read as true from an older
   keyboard), and History says "Delivery unconfirmed". A separate writer
   warning explains when the final text came from local cleanup instead.

   Notes and Mail are stubs in the iOS 27 Simulator and third-party apps
   (WhatsApp, Chrome) cannot be installed there, so they have had no run;
   the check covers them as any other field. The session log names the app
   each draft was typed in and each check's outcome and duration.
5. A new recording can start during transcription or delivery, including
   from the mic in the writing strip. Starting it leaves earlier marked
   text alone. Stop includes it in the writer's surrounding text. The
   keyboard joins a second draft to the first (`KeyboardDraft.add`): the
   marked text becomes both transcripts, each fitted to the text before
   it, since new marked text replaces the old and a second, separate draft
   would take the first one's place. Each written text takes its own part's
   place in the marked text as it comes, in either order
   (`KeyboardDraft.Swap.waiting`; a written text with a line break is not
   marked, and the field keeps that part's transcript until then), and the
   whole goes in with one `insertText` once every part has its written
   text. A field that changed around the draft takes no new part, and that
   dictation's written text comes alone. Whether a draft still waits is not
   read from the phase, which shows only the foreground dictation: the app
   lists the drafts whose written text is still to come
   (`SessionSnapshot.writingDrafts`, from the moment a draft is confirmed
   or given up on, before the offer is withdrawn, until its job ends), and
   the keyboard makes a draft plain as heard once none of its unwritten
   parts is listed or offered and no written text for it waits. The
   app waits for the preceding delivery as described above. The keyboard remembers the
   last eight drafts it typed (`KeyboardModel.typedDraftIDs`, in its own
   `UserDefaults`), so a written text for a part of a draft that ended
   early is marked handled, never typed beside its transcript.

6. A written text whose draft this keyboard no longer holds (the keyboard
   was dismissed or moved to another field) is marked handled and never
   typed beside the draft.
7. A dictation that ends without written text (Cancel, no speech, a
   failure) leaves its draft in the field as heard: the keyboard does not
   take text back out of a field. The Mac does (`DraftStage.withdraw`).

While the keyboard holds a draft, the strip shows a writing animation (one
crest sweeping across five bars) instead of the spinner. The draft then
ends in one of three ways, each one kind of call (`KeyboardDraft`):

| What happens | The keyboard's call | The draft |
| --- | --- | --- |
| The written text comes | `insertText(written)` | replaced |
| A key, Delete, a cursor move, Paste last or Undo on this keyboard (`EditController.willEdit`) | `insertText(draft)`, then the edit in the same turn | plain text, as heard, with the edit after it |
| A switch to another keyboard starts (the globe's touch, or the strip's next keyboard; `KeyboardViewController.handleInputModeList`), before the switch itself | `unmarkText()` | plain text, as heard |
| The keyboard is dismissed, the field changed without the keyboard (read every 0.1 s and on `textDidChange` and `selectionDidChange`), or no written text comes | `unmarkText()`, and nothing else in that turn | plain text, as heard |

A new draft is marked only in a poll that began with none, or that began
with a held draft no call of that turn has changed (step 5), and the poll
that ends a draft with `unmarkText` types no result: either would reach
the host before the `unmarkText` and replace the draft. Paste last and
History always have the written text.

When another app is opened over a draft, iOS tells the keyboard seconds
later, and what the keyboard writes until then reaches no field: back in the
app, the field still shows the draft marked, no keyboard holds it, and the
next key would replace it. A keyboard cannot tell which of its writes were
lost. So it keeps the app and input session of the last draft it typed
(`KeyboardModel.lastDraftPlace`, in the keyboard's own `UserDefaults`, since
iOS often ends the keyboard's process while its app is away), and the first
poll of the next input session in that app sends one `unmarkText` and
nothing else (`settleLeftDraft`), then forgets the place. The draft is then
plain text, as heard. Where nothing is marked the call changes nothing. A
session in an app the keyboard cannot name gets one `unmarkText` too, since
it may be that app (a new keyboard process can name none), and the place is
kept until that app is named; a draft typed where the app could not be
named is settled in the next session of any app.

The keys plan an edit from the text before the cursor before they make it:
autocorrect counts its Deletes from the word it read, and a word-wise move
its offset. The proxy leaves a marked draft out of that text. So while a
draft is held, the keys read the proxy's text with the draft added
(`KeyboardDraft.textBefore`, through `TypingBridge.documentContextBeforeInput`),
and the keyboard's own cursor moves and Paste last make the draft plain
before they read. Shift reads the same text: the host tells a keyboard
only of changes made elsewhere, so after marking or changing a draft the
keyboard refreshes the keys itself (`KeyboardModel.onDraftChange`). Without
that, Shift stayed as it was before the draft, and after "Earlier line. "
the first letter typed during a draft that ends mid-sentence came out a
capital. Planned from the proxy's text alone, a space after a draft
would have corrected the word before the draft and deleted into both.

After any `unmarkText` the keyboard types no result and marks no draft for
0.05 s (`KeyboardModel.unmarkQuiet`): two polls can run in one turn of the
run loop. A key, Delete, cursor move, Paste last or Undo tapped in the turn
of a `setMarkedText` or `unmarkText` runs on the next turn instead
(`KeyboardModel.markedTextThisTurn`, `EditController.runsNow`): the host
would apply it first, so it would land before a new draft, which then went
in twice, or replace a draft just made plain. Paste last waits the same way, and a result waits for the next poll. The keys read the text before the cursor with
the edits still waiting in it (`EditController.projected`), so a word-wise
Delete reads each next word after the last one it took. That counts inserts
and Deletes before the cursor only, not a waiting cursor move or a Delete
over a selection. The deferral was checked against the fake host
(`HostField`); no Simulator tap landed in such a turn.

The keyboard does not show a spinner in the field before the draft
lands. It would be marked text too, and a host commits marked text as
plain text when focus moves or iOS ends the keyboard, which would leave a
spinner glyph in the user's text. The strip's spinner shows the wait
instead.

### Returning to the app

The keyboard learns the host's bundle ID from two private UIKit surfaces
(`HostAppResolver`, the approach Dictus uses): `_hostProcessIdentifier` on its
input view controller gives the host's pid, and
`_UIKeyboardArbiterClient.currentClientState` reports (bundle ID, pid) pairs.
The pairs go into a pid table that lives as long as the keyboard process. The
arbiter often still names the previous host when the keyboard appears, and
after a bounce it names VoiceiQ or nothing, so the table keeps every pair it
has seen: a host seen once in this keyboard process resolves from then on.
Pids are handed out in sequence, so a stale entry would need a pid wrap to
point at the wrong app. iOS offers no list of installed apps.

`HostReturn.returnToHost` tries, in order:

1. `AppLauncher.open(bundleID:)`: private `LSApplicationWorkspace
   openApplicationWithBundleID:`, the same as picking the app in the app
   switcher. It works for any app and resumes it where it was, including
   Safari. The app confirms it left the foreground a second later; if not,
   it falls through.
2. The app's return URL from the `KnownAppSchemes` table. An `https` URL opens only as a universal link
   (`universalLinksOnly`), so it never lands in Safari.
3. The swipe-back screen.

System UI hosts (SpringBoard, Spotlight, SafariViewService, Shortcuts UI and
compose extensions) skip step 1. Nothing about it is in Settings: it works
without setup. The session log has a
`return to <bundle id>: launched | launch did not leave the app | launch refused | url opened | url failed | no return link` line.

History and Home show the target app's name from its bundle ID
(`AppNames`): the built-in table first, then a name looked up once on the App
Store (`https://itunes.apple.com/lookup?bundleId=`, only the bundle ID is
sent; Apple apps are skipped) and cached, then a guess from the last
meaningful bundle ID segment (`com.acme.notes.ios` → "Notes", not "Ios").

### The background session

Dictation and meeting recording use the shared [sleep guard](POWER_MANAGEMENT.md).
It disables Auto-Lock while VoiceiQ is in front, and restores it when no
dictation, meeting recording, or meeting write-up (transcript and notes) remains. It cannot control Auto-Lock in the
keyboard's host app. A warm microphone alone does not hold the sleep lock.

iOS lets a backgrounded app start a *mixable* recording only while it is
already recording. The SDK header (`CoreAudioTypes/AudioSessionTypes.h`,
`AVAudioSessionErrorCodeCannotStartRecording`, `'!rec'`) states the rule:
"The app is not allowed to start recording, usually because it is starting a
mixable recording from the background". Measured on device (builds 13 to 15):
silent playback alone and a Live Activity both failed at the second in-place
start; only an open mic worked. Two alternatives were tried and removed: a
Picture in Picture keeper (held the session, but left a tab at the screen
edge) and a non-mixable "Background audio" session with the mic closed (did
not start in place on the owner's device; removed on 2026-10-21 along with
the Skip app switching picker).

`KeepAliveAudio` is the one keeper. It plays silence on a `.playAndRecord`
session (default to speaker, A2DP, mix with others; HFP only while a
dictation set to Bluetooth records) and taps `inputNode` without keeping the buffers,
so the mic stays open and the orange dot shows. `VoiceSession.isActive` says
whether it is up. It lasts `MobileSettings.warmWindow` after each dictation
(Settings › Dictation › "Keep mic on after dictating": Never, 5 s to 12 h,
default 30 s; key `warmWindowSeconds`), counted from when the text is
delivered; Home shows "Turns off in" with the countdown. With "Never" the
session ends once the text is delivered, so the next keyboard tap opens
VoiceiQ again. The audio session stays open until then: it is what keeps iOS
from suspending the app while a slow transcription runs, at the cost of the
mic dot showing until the text arrives.
`AudioCaptureEngine` never configures the session, so each dictation's capture engine records into it.

Settings › Dictation › Microphone (`MobileSettings.microphoneChoice`, key
`microphoneChoice`) picks what a dictation records from: Automatic (the
default) takes a wired headset's mic, then USB, then the car's in CarPlay,
then the iPhone's; iPhone always takes the iPhone's; Bluetooth takes the same
list with Bluetooth hands-free and LE mics before the iPhone's, and is the
only choice that adds `.allowBluetoothHFP`, so AirPods or a car switch to
call audio only while such a dictation records. Between dictations the warm
session always pins the iPhone's mic without HFP: `AppModel`'s capture
factory calls `VoiceSession.useDictationInput()` before each capture engine
starts, and the session returns to the iPhone's mic once transcription
starts (capture has stopped by then), and again at `.warm`. Meetings record from the warm session's input, the iPhone's
mic. The setting replaced the Bool `preferBuiltInMic`: a stored `true` reads
as Automatic and `false` as Bluetooth until the user picks again. The port
orders come from Hex (see `THIRD_PARTY_NOTICES.md`).

Dictation always records the raw mic in the `.default` session mode. The
Voice isolation setting (Apple voice processing and the `.voiceChat` mode)
was removed in 0.12.0: it added about 1.2 s to the mic start, moved AirPods
to call audio for every dictation, and never showed better accuracy
(activities/2026-12-07-remove-voice-isolation.md). Its synced value is
retired as described under settings sync below.

A session that the keyboard started shows a Live Activity (Settings ›
Dictation › "Show in the Dynamic Island", `MobileSettings.showsSessionActivity`,
on by default; "Show on the Lock Screen" on iPad). It is how the user stops
or cancels a dictation while no VoiceiQ keyboard is on screen. While a
dictation starts or records, the activity has Cancel and Stop. While a result
waits for its field, the activity says "Text ready" and has Copy, which puts
the text on the clipboard and marks it handled. The activity is a control,
not a keeper: the open mic is what lets the app record in the background.
ActivityKit starts an activity only from the foreground, so
`VoiceSession.refreshActivity` starts a missing one the next time the app is
in front. The activity ends with the session, so "Text ready" shows only for
the warm window. The result stays pending without it.

The session also ends when the user taps End (app or Dynamic Island) or when
an audio interruption cannot be resumed. A call or Siri interruption
finalizes an in-progress dictation, so the words are kept. Settings ›
Dictation has an "Open Action Button settings" button
(`App-prefs:ACTION_BUTTON`, falling back to VoiceiQ's page in Settings).

Home shows "Skips app switching" while the session is up and "Needs app
switching" otherwise. The session log (Settings › Advanced) records session
starts and background mic starts.

### Action button

`DictationControl` (in the widget extension) is a Control Center control,
"VoiceiQ Dictate", which the user can assign to the Action button. Its
`ToggleDictationIntent` is an `AudioRecordingIntent` and a
`LiveActivityIntent`, so iOS runs it in the app's process (launching it in the
background if needed) and lets it open the mic without bringing VoiceiQ
forward. It calls `ActionButtonBridge.toggle`, which `AppModel` sets at launch:
stop the dictation in progress, or begin a session with a Live Activity (iOS
requires one for an audio-recording intent) and start a dictation for whatever
app is in front. The keyboard follows the shared snapshot like any other
dictation. When a VoiceiQ keyboard stops it, the text goes to that keyboard's
field. Otherwise a keyboard already present at the start can receive it.
[Where the text lands](#where-the-text-lands) says what happens to it.

The control is a `ControlWidgetToggle`, on while a dictation starts or
records. Its value provider reads `SharedStore.isDictating()`, which is the
snapshot phase `starting` or `recording` with a live heartbeat.
`VoiceSession.publish` calls `ControlCenter.reloadControls(ofKind:)` each time
the phase enters or leaves those two, so the control stays lit for the whole
dictation and should turn
off when it stops from any path. A press, from Control Center or the Action
button, runs `SetDictationIntent`, a `SetValueIntent` with the same work as
`ToggleDictationIntent` (`ActionButtonBridge.run`). It ignores the value iOS
passes and toggles the real state: the app's reload does not always reach the
control (seen after a cancel on the keyboard), and a press on a control left
on must still start a dictation.
`ToggleDictationIntent` stays the App Shortcut, because a `SetValueIntent`
would make Siri and Spotlight ask for its value.

### iPad

The app and both extensions target iPhone and iPad (`TARGETED_DEVICE_FAMILY`
`1,2`). The iPhone stays portrait; the iPad supports every orientation, so it
runs full screen, in Split View and in Stage Manager windows.

Layout follows the horizontal size class, not the device:

- Regular width (an iPad window wide enough): History, Notes and Settings
  use `ListDetailNavigation`, a `NavigationSplitView` with the list on the
  left and the selected item on the right. Neither column shows a title or
  a bar background: the tab bar above names the page, and in Settings the
  open section's row is tinted in the sidebar (`List(selection:)` over
  `SettingsSection`). Pages pushed inside the detail column keep their
  title and back button. History's detail is keyed by the dictation id
  (`.id(record.id)`); without it the split view kept the first dictation's
  state when another row was picked. Home puts the session, setup and
  hardware keyboard cards in one column and Try it, stats and recent
  dictations in a second.
- Compact width (iPhone, narrow iPad windows): the iPhone layout, with a
  `NavigationStack` per tab.

On iPhone the bottom tab bar shrinks to the current tab's icon while a page
scrolls down (`tabBarMinimizeBehavior(.onScrollDown)`, iOS 26 and later).

Scrolling pages cap their content with `.readableWidth()` (720 pt; Home 1080,
onboarding 560). The tab bar is the system one, which iPadOS draws at the top.
Copy that names the device ("Use iPad microphone", "kept on your iPad") reads
`UIDevice.localizedModel`.

#### Hardware keyboards

With a keyboard case attached, iPadOS shows no on-screen keyboard, VoiceiQ's
included, and only Apple's own keyboards have hardware layouts. The case's
dictation key always starts Apple's dictation; apps cannot receive it or
change what it does. So on iPad the keyboard is not the way in.

The way in is `ToggleDictationIntent`, the same intent as the Action button
control. `VoiceIQShortcuts` (an `AppShortcutsProvider` in
`VoiceIQMobileApp.swift`) publishes it as "Dictate with VoiceiQ" with no
setup, so it runs from:

1. Control Center: the VoiceiQ Dictate control.
2. Spotlight: ⌘Space, "Dictate with VoiceiQ", Return.
3. Siri: "Dictate with VoiceiQ".
4. A key combination of the user's choice: put the action in a shortcut in
   the Shortcuts app, then assign that shortcut in Settings › Accessibility ›
   Keyboards › Full Keyboard Access › Commands. iPadOS has no other way to
   bind a global key to an app action; Full Keyboard Access also draws focus
   rings while it is on.

Run it once to start and again to stop. No keyboard types the result, so after
two seconds it goes on the clipboard (the existing `copyIfNotTyped` path) and
the user presses ⌘V. The session log records whether the clipboard write took
effect (`UIPasteboard.changeCount` before and after) and whether the app was
in the foreground or the background at that moment.

On an iPad, which has no Dynamic Island, iPadOS shows the Live Activity as a
banner for a few seconds when it starts and then hides it. It stays on the
Lock Screen only. An app cannot keep the banner on screen, so the Control
Center toggle is the in-session indicator and the way to stop. On iPad, Home, onboarding's switch page and
Settings › Dictation show these steps in a "Hardware keyboard" card in place
of the Action button section.

### Setup status

`SetupMonitor` (app) publishes `SetupStatus`: microphone permission, whether
the keyboard is added, Full Access, and Live Activities. It rereads the App
Group with `SharedStore.reloadFromDisk()` whenever the app becomes active, when
the keyboard pings `io.blue.voiceiq.bridge.keyboard` (`SharedStore.noteKeyboardSeen`,
posted each time the keyboard appears), and on `activityEnablementUpdates`.
Returning from Settings with Full Access turned on shows it as granted without
restarting the app, once the keyboard has opened: iOS gives the app no way to
read the Full Access switch, so until the VoiceiQ keyboard has run with it,
the "Dictation from the keyboard" row shows "Waiting…", and the Try it card
shows how to switch to the VoiceiQ keyboard with the globe key.

Permissions can be taken back after onboarding (2026-09-30):

- Microphone switched off in Settings: iOS ends the app, and the next launch
  shows the Microphone line unchecked in Finish setup and "Set up" on
  Settings. A keyboard tap that opens the app (`startFromKeyboard`) no longer
  opens a session that cannot record and sends the user back to the host
  app: with no ready pack in TinyASR mode, no approved key in cloud mode or no microphone it stays in VoiceiQ with a banner and,
  for the microphone, the Keyboard & Permissions sheet (Settings button when
  denied; when not yet asked it asks). Start meeting does the same. The
  Action button's intent throws `ActionButtonRefusal` with the reason
  ("Allow the microphone in VoiceiQ"), because nothing else is on screen to
  show it. A tap in the keyboard while a warm session runs still gets the
  keyboard notice, as before.
- Keyboard removed from Settings › Keyboards: `SetupStatus.current()` clears
  `keyboardSeenAt`, so for a keyboard added back the Full Access row reads
  "Waiting…" until it runs with Full Access again, instead of "Allowed".
- Full Access switched off: the keyboard shows "Allow Full Access", which
  opens `voiceiq://keyboard/setup`. That link is sent only by a keyboard
  without Full Access, so the app clears `keyboardSeenAt` on it before showing
  the setup sheet. The keyboard cannot report this through the App Group,
  which needs Full Access.

Onboarding saves its page in `MobileSettings.onboardingPage`,
so a trip to Settings resumes on the same page.

Onboarding (`OnboardingView`, 0.8.0) has four pages, each one benefit and
what it needs, with no separate intro slides: the microphone ("Talk.
VoiceiQ types.", over `DictationScene`, VoiceiQ's keyboard dictating a
reply), the provider key cards ("Connect a provider"), adding the keyboard in Settings, and switching to it with the globe key. Set up later skips the key page without enabling cloud transcription. A saved or synced key needs this device’s approval. Page titles shrink
to fit except at the accessibility text sizes. Each page's
`Step.isDone(_:)` reads `SetupStatus`: microphone granted (and Live
Activities on, so the card about them on that page can be read), keyboard added
(`AppleKeyboards`), and Full Access, which the keyboard proves by running
(`keyboardSeenAt`). When a page's step becomes done while it shows, or is
already done when the user moves forward onto it, the page shows its check,
plays the success haptic and moves on after about a second and a half,
with no Continue on screen meanwhile; the footer then ignores taps for 0.6 s
so a late tap can't press the next page's button. Back onto a page that is
already done stays there and offers Continue; Back onto one that is not done
moves on once it is. With VoiceOver on, pages announce the check and wait
for Continue instead of moving on.

A button shown before a system permission prompt says Continue, never Allow
or Grant (App Review guideline 5.1.1(iv)), here and in Settings › Keyboard &
Permissions, and onboarding's microphone page has no Not now: the only way on
is through the system prompt. With the microphone denied, the row says it is off and the page
offers Open Settings instead.

The switch page is the last. Its field takes focus as the page opens, so
the keyboard is up with the globe key in view (with VoiceOver, after the
title has been read). Above the field is the VoiceiQ keyboard's suggestion
row to look for (`VoiceIQKeyboardDrawing(showsKeys: false)`), short enough
that title, row, field and status fit above the keyboard on an iPhone SE.
The page has no Done bar over the keyboard; its footer stays above it: Skip for
now, then Start using VoiceiQ once the keyboard reports in; it doesn't move
on by itself, so the field can be used to try dictating; with VoiceOver it
announces "VoiceiQ keyboard is on". Until Full Access
is confirmed, its status line points to Allow Full Access: iOS gives the
app no reliable sign of which keyboard is up, so it is not timed.

The keyboard guides live in `KeyboardGuides.swift`.
`VoiceIQKeyboardDrawing` draws the VoiceiQ keyboard after the keyboard's own
colours and proportions (`KeyboardView`, `FullKeyboardPalette`,
`KeyboardMetrics`), scaled to the page: the suggestion
row with cursor control, Paste last and the blue Dictate pill (`TalkMark`),
and while recording, Cancel, the timer and Stop in one capsule over the red
glow. `KeyboardSettingsWalkthrough` animates VoiceiQ's page in Settings
(Keyboards, the VoiceiQ switch, Allow Full Access and its alert) in the
app's own tokens. Open VoiceiQ Settings (`openAppSettings()`) opens
`UIApplication.openSettingsURLString`. In the iOS 27 Simulator that lands on
Settings' home page, not VoiceiQ's page; an empty `Settings.bundle` was added
as an attempt to fix it and made no difference there (2026-11-29). A real
iPhone is unchecked; if a TestFlight device shows no difference either, the
bundle goes. Settings' private addresses don't help: `settings-navigation://`
has no handler for third-party apps, and `app-prefs:<bundle ID>` shows the
home page. Page 3 names the path, Apps › VoiceiQ › Keyboards. The keyboard's `voiceiq://keyboard/settings` link opens the same way. `GlobeSwitchDemo` animates holding the globe key and picking VoiceiQ
for the Try it card. The guides loop while on screen and hold one frame
with Reduce Motion, with every caption shown as current. The drawings cap
Dynamic Type at xLarge. Settings › Keyboard & Permissions and the Try it
card reuse them, and the Keyboard & Permissions page uses the same
`SetupCheckRow` checklist as onboarding.

### Design system

`iOS/App/Sources/Design/Theme.swift` holds colours, radii, spacing and type
(Google Sans Flex, bundled in `Resources/Fonts`, registered through
`UIAppFonts`). `Components.swift` holds the shared pieces: `PillButtonStyle`
(`.primaryPill`, `.secondaryPill`, compact variants), `Card`, `GroupLabel`,
`BrandMark`, `StatusChip`, `CheckLine`, and
`.keyboardDismissable()` (a Done button above the keyboard plus interactive
scroll dismissal). Every CTA uses a pill style. The launch screen shows the
app mark (`LaunchMark`, `LaunchBackground`). The brand image sets are
rendered from the app icon.

### Notes

The Mac's Meetings tab is called **Notes** on iPhone and iPad: the phone cannot
record calls, so the feature is a recorder for notes, not a call companion. The
code keeps the `Meeting*` names. Notes run in the app like a recorder: Record
notes, the phone records the
room with the mic, Stop, then `MeetingEngine` transcribes and writes notes. The
Live Activity shows the running time with a Stop button. iOS does not allow
recording other apps' or call audio, so `SystemAudioTap` writes an empty
`system.caf` and the pipeline treats every meeting as in-person: there is no
far-side reference, so `MeetingTranscriber.callAudio` skips echo cancellation
(the WebRTC AEC3 xcframework ships a macOS slice only and is not linked on
iOS). Speaker linking, meeting-type notes, suggested speaker names and Redo
(notes only, or transcript and notes) work as on the Mac. Dictation is refused
while notes record. Notes are transcribed by AssemblyAI after you stop, as on the
Mac; there is no live transcript while they record.
Folders work as on the Mac (MEETINGS.md, Folders): the folder button in the
list's toolbar shows one folder and makes, renames, or deletes folders; the
folder button on an open note, or a swipe right on a row (Folders, which
opens a sheet) files it.
A swipe right on a note's row also offers Rename (a title of your own that
Redo notes keeps; MEETINGS.md, Renaming a meeting), and a swipe left offers
Delete, which asks first; the note page's More menu offers Rename… and
Delete… too. A dictation's page has a Delete button beside the row's swipe.
Rows have no ⋯ button or long-press menu: on iPhone and iPad every
row action, in Notes, Home and Dictionary, is a swipe. A long press on a line
of a note's transcript offers Edit (a sheet with the line's words) and
Delete (MEETINGS.md, Editing the transcript).

### Keyboard

A full English QWERTY keyboard with VoiceiQ's shortcut row on top. The typing
keyboard is Hex's (`anomalyco/hex`, MIT), vendored under `iOS/Keyboard/Hex`;
the shortcut row, the recording strip, the edit panel and the dictation
hand-off are VoiceiQ's. The keyboard never records: Dictate hands off to the
app as before.

**Slide to delete characters.** Drag left from Delete before it starts repeating.
The whole row becomes a ruler. The field’s caret moves back one character
per third of a letter key (10–12 points). The text between the moving caret
and its starting point is what will go. The suggestion row shows nearby
words and highlights just that text. Slide right to shrink the highlight.
Lift with “ing” highlighted in “after working” to leave “after work”.
The normal row returns on lift, cancellation or loss of the caret.
Return to the start or cancel to keep everything.
Tap Delete for the usual backspace, or hold still for accelerating repeat.
If the field already has a selection, dragging left by 10 points stops
repeat. Lifting deletes only the selection.
If a draft is pending or the field supplies no usable text on this line,
there is no ruler. A drag left by 10 points then ends the touch before repeat
starts: it deletes nothing and lifting does not tap. A tap or a stationary
hold still deletes as usual.

`DeleteRulerSwipe` snapshots the context iOS supplies. `DeletePreviewStrip`
uses only the original line and its verified suffix, the same range used on
lift. Once visible, the last preview wins over any change in finger position
reported only on lift. Suggestions stay hidden through the edit until the
preview leaves the screen. The strip measures outward from the suffix and
drops distant words before scaling a long highlight to fit. It never
reads the proxy or edits the field. No secure field or missing context can
start a preview. The public
[`UITextDocumentProxy`](https://developer.apple.com/documentation/uikit/uitextdocumentproxy)
can move the caret but exposes no setter for another app’s selection or
text styling. Marking text inserts a composition, so the gesture uses only
`adjustTextPosition(byCharacterOffset:)` to preview. It never deletes and
retypes to preview. It moves one host unit at a time, checking for an entire
character or a smaller fragment at each step. That handles fields that count
characters, Unicode scalars or UTF-16 units. Character boundaries come from
the original line because a rolling window can split accents or change how
regional indicators pair into flags. The ruler stops if newly visible text
shows that the next character is a fragment. If the host fails to confirm
the first step, lifting does not trigger a tap. On lift it retraces each confirmed
step and checks both sides of the caret before deleting. A host
that changes or delays its context can prevent a commit or caret restoration.
The preview stops at the current line or the edge of the context the host
shares, whichever comes first. If repeated characters could make both sides
look unchanged after a move, the keyboard skips that step. If the keyboard
loses track of the caret mid-drag, it hides the ruler without waiting for lift
and skips deletion. Past the 10-point threshold the ruler appears first, at
offset zero, and the caret stays put until it is drawn. The field must still
read as it did at touch-down, so a host edit before the threshold shows no
ruler and ends the touch without a tap. `KeyboardView`’s `onAppear` calls
`TypingBridge.deleteRulerAppeared(_:)` with its slide number, which waits two
display frames and then calls `KeyboardKeyPlaneView.deletePreviewDidAppear(_:)`;
a ruler from an earlier slide releases nothing. Moves meanwhile only keep the
finger’s latest position, and the first step goes straight there. A finger
back under the threshold by then still has the caret checked. A lift before
that frame steps only as far as both the last reported move and the lift
reach, so a lift back at the start takes no step and no haptic tick;
cancellation never steps or deletes. The ruler’s retracting clip narrows its
margin with its width, so it shrinks to nothing. If the host refuses the first step, the ruler
retracts and lifting does not tap. Only a host that sets
`deletePreviewDrawsLater` (`TypingBridge`) waits; elsewhere, as in the engine
tests, steps start at once. The keyboard’s own undo history
clears on cursor movement as it does for the trackpad.
`TypingBridge` uses the actual Delete row’s
frames, so the ruler needs no extra keyboard height.

**Layout** (`KeyboardView`). The keyboard is exactly as tall as Hex's own:
VoiceiQ adds no row.

- The suggestion row holds VoiceiQ's shortcuts at its ends: cursor control
  and Paste last dictation on the left (on the cursor page only its own key
  has it), Dictate (a waveform in front of VoiceiQ's mark, on the blue pill)
  on the right; without Full Access Dictate opens the app's setup. All
  are 44 pt wide with 6 pt gaps (`TypingBridge.buttonWidth`), and the row is
  laid out between the keys' outer edges, so the buttons line up with the
  keys in every orientation (`stripRow`, from Hex's `onStripRowLayout`). Hex's
  suggestions sit between them (`KeyboardLayout.reservedStripEnds`,
  `0003-voiceiq-strip-row.patch`). A long suggestion shrinks from 15 pt down to
  10 pt to fit whole (`0008-voiceiq-strip-fit.patch`). When a word would need
  less than 13 pt beside both left buttons, Paste last leaves the row for the
  cursor page and comes back only between words (`TypingBridge.fitEnds`). When
  a word would not fit a third of the bar even at 10 pt, as "Incomprehensible"
  on the iPhone SE and 17 Pro in portrait, two suggestions share the bar in
  halves, as Apple's bar does; a lone suggestion takes the whole bar. Tapping Paste last with nothing dictated yet
  shows "Nothing dictated yet" (without Full Access, "Allow Full Access to
  paste dictations"), in secondary text and announced to VoiceOver; the app's
  own notices stay red. In the middle,
  VoiceiQ's own items replace the suggestions while they show: "Open VoiceiQ
  to finish", a notice from the app, or the Dictionary offer. While a
  dictation runs, the recording strip (Cancel, the live LevelWave
  waveform and the time, Done) takes the whole row until the text is
  delivered; Cancel and Done are the same size as the row's buttons and sit
  at its ends, where the shortcuts are.
- Hex's keyboard (`FullKeyboardView`, hosted by `TypingBridge`): the
  suggestion bar (predictions and the pending auto-correction), letters,
  123 and #+= layers, emoji with search, slide to type, the space-bar
  trackpad, accent pop-ups, smart punctuation and number pads for number
  fields. English only: `TypingBridge` pins the keyboard to English QWERTY
  (`languageOverride`, `HexLanguageSettings.swift`), so there is no language
  list, no space-bar language swipe or label, no second autocorrect language
  and no language detection, and only English data ships (the `en.hextm`
  word model, its `en.spellings` and the English emoji search index). Since
  Hex `f5819f4c` the model holds names, days and places ("Claude", "Monday",
  "London") and newer words ("ChatGPT"), so they can be swiped and typos of
  them are corrected; a correction to a name takes its capital, and
  `en.spellings` gives words their own spelling ("chatgpt" becomes
  "ChatGPT", "github" "GitHub"). English swipe no longer ranks names lower. The globe key shows only
  when iOS asks for one (`needsInputModeSwitchKey`), as on the iPhone SE.
- Since Hex `aba95a8f`, typing and swiping behave as follows:
  - Double letters in a swipe: a small loop or a pause on a key counts as
    its letter twice, so "too" and "to", "off" and "of", "pool" and "poll"
    are told apart (`SwipeDecoder+Gesture.swift`). The path also takes
    iOS's in-between touch samples (`coalescedTouches`), so fast corners
    aren't cut.
  - A swipe that crosses a punctuation or digit key before it has gone a
    key's width stays a swipe.
  - A thumb that lands low on a key of the bottom letter row (z to m) and
    slides down onto the space bar types a space, not the letter or a
    swiped word.
    The space bar also takes half of the 9 pt dead strip beside the emoji
    key. A touch that drifts a few points across a key's edge keeps its
    key. A space bar the finger has slid on doesn't start the trackpad.
    A quick two-key roll types the letter it went down on, unless what it
    spells is a common word ("we", "as", "ok") or one of your own words.
  - Return finishes a word typed on the keys as space does: the word's
    autocorrection or text replacement goes in, then the new line. After a
    swiped word, return adds only the new line, and after a dictation's
    last word only a text replacement can change it: return corrects a
    word only when the keys hold a tap for each of its letters
    (`0013-voiceiq-return-typed-words.patch`), so a dictated word, even
    with its last letters retyped, is left alone. Send never sends an
    autocorrection of it you didn't see, and learning from dictation fixes
    never takes one for yours. The word before it is revised at return
    ("well see" to "we'll see") only if it was typed whole on the keys
    too, so a dictated "Well" before a typed "see" stays. A word typed
    with an apostrophe ("don't") isn't corrected at return either: the
    apostrophe clears the keys' taps.
    Space is unchanged. A Send key ends the dictation's edit window before
    a typed word's correction goes in (`TypingBridge`, `onReturnKey`).
  - Spatial autocorrect is calibrated: a valid word of four or more letters
    in the model's rare tail is scored no rarer than a valid word the model
    lacks, and an English inflection ("-s", "-ed", "-ing", "-ly", "-er")
    is scored from its stem when the stem is commoner, so such words are
    corrected away less often. When two rewrites of a valid word score
    almost the same, space needs clearer evidence to change it. The strip
    offers "she'd" for "shed", as it does "she'll" for "shell". For a
    start of up to six letters (three before), the strip offers the typing
    model's completions, likeliest in the phrase first, ahead of
    `UITextChecker`'s.
    They are only offered: what space does is unchanged, and
    `0009-voiceiq-unfinished-words.patch` still covers starts of one to
    three letters.
  - Backspace-retype undo: delete an autocorrection back to where it began
    and type what you had typed again, and space or return keeps it. Learn
    how I type counts that as an undone autocorrection, as it counts the
    strip's revert. Learn how I type's per-key offsets are capped at a
    quarter of a key, and a tap that the next-letter odds moved to a
    neighbouring key no longer teaches an offset. Caps Lock stays on when
    shift is pressed while another finger still holds space or delete, but
    only while that held key hasn't gone in yet: a letter typed meanwhile
    commits it, and then shift turns Caps Lock off as usual.
- Since Hex `5a9d956c`:
  - Previous-word repair (`RetroactiveWordRepair.swift`): when space or a
    closing mark finishes a word, the word before it may be changed in its
    light: an apostrophe or a sound-alike ("well see" to "we'll see", now
    also "were going" to "we're going"), or, for a word typed whole on the
    keys, a near-miss its taps allow ("form the" to "from the"). Only in
    plain text fields, within 5 s, with no selection, cursor move or other
    change around the cursor, and never a word you kept, a Dictionary word,
    a capitalised name mid-sentence or a word typed with an apostrophe. The
    strip's left slot then offers the two words as they were, and one
    backspace puts them back (the word after stays). An undone change isn't
    made again in the session, and the strip's right slot offers it back
    until you type on.
    A dictated word can be changed this way at space, as in Hex: the change
    shows in the field and the strip and one backspace undoes it. Return
    never makes it on a dictated word (`0013-voiceiq-return-typed-words.patch`
    drops the previous word unless it was typed whole), even when the host
    echoes the space, which since this sync no longer forgets the previous
    word.
  - Swipe: steadier on real strokes and faster to decode
    (`SwipeDecoder+Kinematics.swift`). Hex's per-key swipe spreads
    (`en.hxkg`) and its extra English word list (`en.valid`) are not
    shipped (`MANIFEST`), so the keyboard uses the stock spreads and
    `UITextChecker`, as before. The typing model's vocabulary was refreshed
    (`en.hextm`, same size).
  - Holding the space bar for the trackpad gives a short pop when it takes
    hold, with Full Access and Key haptics on. Hex's Labs trackpad boundary ticks and
    Core Haptics key ticks stay off: VoiceiQ has no switch for them.
  - The typing journal saves at most every 2 s off the main thread, and
    at once when the keyboard hides, iOS warns of low memory, or the host
    app leaves the foreground.
  - Hex's split-keyboard layout of its Full Access hint and live dictation
    panel (iPhone Duo) don't apply: VoiceiQ has no Hex key, so neither shows.
- Since Hex `7b1d4281` (activities/2026-12-07-hex-keyboard-sync.md):
  - Own words: under Learn how I type, a word no dictionary knows, typed
    whole on the keys with taps that fit its letters, and kept in three
    keyboard sessions is learned (`LearnedWordsStore`: at most 10,000 words
    or 256 KiB; counts on the way kept for at most 300 words and 60 days;
    App Group keys `keyboard.learnedWords.*`). Nothing new is stored with
    the switch off, in a secure field, or from a dictated word. Erase what
    it learned removes these keys too.
  - Adaptive touch also runs without Full Access (`0011`), in memory.
  - English typing policy (`TypingDecoder+Policy.swift`): technical tokens
    and precise unknown names are left alone, a missed space before a
    shifted name is split, unknown name possessives get their apostrophe,
    and an ambiguous shifted neighbour of I waits for the next word. It
    reads `en.names` (236 KB, memory-mapped on the first name check, not at
    keyboard start).
  - With the number row on, the 123 page's band above the digits holds
    `[ ] { } # % ^ * + =`.
  - Two spaces after a closing mark (`)`, `]`, `”`, `’`, `"`, `'`) type
    ". ", and the Paste chip no longer offers a copied file's path.
  - Strip suggestions are worked out on a serial queue (`SuggestionWorker`);
    space still decides at once.
  - Hex's Labs features (Shift key targets, Smart context autocorrect) stay
    off with no switch, and the Smart context model is not shipped or
    downloaded. (Both on since `0866310d`, below.)
- Since Hex `0866310d` (activities/2026-12-08-smart-context-keyboard.md):
  - Smart context autocorrect is on (below), with the app downloading its
    model, and Shift key targets are on (Hex's new defaults, `a70b93f1`).
  - Sentence-aware slide to type: with the model loaded, swipe candidates
    are re-ranked by the sentence so far, and a swiped word can be repaired
    once the next word comes, with the same one-tap undo (`5d1fcbe2`).
  - Double-tapping Shift right after an automatic capital locks caps
    (`185b2ec9`); closing quotes after an inch mark (`5"`) are told apart.
    A `"` after a space with a space after it closes an open quote
    (`"hello " then`), so a quote typed after a slid word that follows is a
    new opening one, with its space (`0027`).
  - Hex's Labs › Clipboard history panel (`479761d8`) comes with the code and
    stays off: VoiceiQ has no switch for it. Hex's swipe in more languages,
    Core Haptics key ticks and trackpad haptics are on by Hex's new defaults;
    VoiceiQ ships English only, and the haptics need Key haptics and Full
    Access as before.
  - Learn how I type is always on (`0025`); `0004` (a kept word held for the
    session only with it off) is gone with the switch.
- Since Hex `49feaee9`:
  - A low tap on **i** can still give “that is” for “that js”. Fast taps near
    a key border use the preceding letters. Two thumbs can overlap without
    starting a swipe as easily. A turn in a swipe needs a tighter loop to
    count as a double letter.
  - The strip keeps its previous suggestions visible while it works out new
    ones. It ignores taps on stale suggestions. Smart context uses the same
    downloaded model for next words and completions. Without it, the strip
    uses the bundled model.
  - Repeated fixes of “its” to “it's” count alongside context. One undo
    reduces that preference without blocking the correction.
  - With smart quotes on, tapping `"` after a space inside an open quote
    closes it at the end of the field, before whitespace or before closing
    punctuation such as `,`, `.`, `)` or a curly quote. The typed space
    stays. Before a word, the same key can open a nested quote. After an
    opening bracket or newline it opens one even at the end of the field.
  - The docked iPad keyboard reserves 44 pt for the shortcut bar on iPadOS
    26 and drops that space on 27. Floating keyboards keep their size.
  - Row-one digits, hiding the comma, extra punctuation on a held period,
    emoji favourites and holding space to dictate stay off.
- The edit panel (`EditPanel`, `EditController`), in place of the keys, in
  three rows of one height: line start, previous word, left and right chevrons
  that repeat while held, next word and line end; then copy, cut, paste (Full
  Access), Paste last dictation, undo and redo; under them the globe (only when
  `needsInputModeSwitchKey` is true), a blank space bar, delete and return. A
  dictation that starts closes it.

**VoiceiQ, not Hex.** VoiceiQ changes Hex's keyboard only through
`iOS/Keyboard/Sources/HexGlue` and the patches in `iOS/Keyboard/Hex/patches`:

- No Hex key or logo: `HexKeyPlacement.hidden` takes the Hex key out of every
  layout, so the suggestion bar spans the full width, and the bar's
  hold-to-dictate is off (`0001-voiceiq-keyboard.patch`).
- VoiceiQ's look: the return, go and send keys, the slide-to-type trail and
  the trackpad selection use VoiceiQ's accent (the Dictate pill's blue), and
  the keys have the 1 pt under-shadow of VoiceiQ's keycaps
  (`0002-voiceiq-style.patch`). That accent is `VQ.Colors.accent`, the app's
  and the waveform's blue (`KeyboardPalette.accentUIColor` reads
  `VQ.Colors.accentUIColor`). Its dark value is light, so the return key's
  glyph and the accent picker's chosen letter use `onAccent` (#0B1430 in
  dark, 6.5:1) instead of white, which read 2.8:1; key colour themes keep
  white (`0012-voiceiq-accent-ink.patch`). The Dictate pill's mark and an
  active row button use `onAccent` too.
- With Learn how I type off, keeping a suggestion holds the word for the
  session only; Hex would otherwise save it to its learned words
  (`0004-voiceiq-learning-opt-out.patch`).
- Undo dictation deletes the dictation only when the text on both sides of it
  still matches what was there when it went in, so an earlier copy of the
  same words is never the one removed (`0005-voiceiq-undo-context.patch`).
- Hex's clipboard offer and the selection strip's Cut and Copy follow the
  keyboard's real Full Access (`KeyboardViewModel.hasFullAccess`, set in
  `TypingBridge.refreshHostTraits`). The Settings chip on Hex's Allow Paste
  notice opens `voiceiq://keyboard/settings`, and the app opens its own page
  in iOS Settings, where Paste from Other Apps is.
- While VoiceiQ shows its own content in the suggestion row (recording strip,
  notice, Dictionary offer, edit panel), Hex's strip stays hidden: the flag is
  stored and applied again each time Hex refreshes its strip, which covers the
  emoji panel closing and a selection ending
  (`0006-voiceiq-strip-refresh.patch`).
- Spatial autocorrect reads where each key was tapped, so "Hel" with the H
  tapped toward the G scored "Gel" above the typed word. A short start is now
  treated as an unfinished word (`AutocorrectEngine.unfinished`,
  `0009-voiceiq-unfinished-words.patch`): a three-letter start is
  extended only to a clear finish ("wil" to "will"; "Hel" stays, with Help
  offered but not highlighted, because help, hello and held are all likely;
  "th" still becomes "the"), and a 1–3 letter start is not swapped for other letters the
  model ranks below the best completion of what was typed. The same rule keeps
  such words out of the strip's other candidates, including near-misses
  that would displace a completion ("gel" instead of "hello"). A missed space ("iam" to
  "I am") and words the model lacks, such as Dictionary names, are never held
  back. What the strip highlights is what space applies.
- A word the typing model spells with capitals inside it (`en.spellings`:
  ChatGPT, GitHub, iPhone, eBay) keeps that spelling at a
  sentence's start, typed, swiped or offered in the strip: the start-of-sentence
  capital goes only on an all-lowercase word, so "chatgpt" becomes "ChatGPT"
  and "iphone" "iPhone", never "Chatgpt" or "IPhone"
  (`0010-voiceiq-spelling-case.patch`).
- A secure field (`isSecureTextEntry`, including custom and web ones without a
  password content type) gets no auto-correction and nothing goes into the
  typing journal (`TypingBridge.autocorrectionType`,
  `0007-voiceiq-secure-journal.patch`).
- Two fixes to Hex's synced code (`0014-voiceiq-retype-undo-and-double-letters.patch`):
  backspace-retype undo works on a field's first word, where iOS reports nil
  before the cursor once the field is empty, and survives a wrong letter
  typed and deleted before the retype; and a loop or hold on a doubled
  letter's key earns the swipe's double-letter credit even when that letter
  is also earlier in the word ("pepper", "daddy", "bubble").
- Adaptive touch leaves only its own file (`adaptive-touch-v2.bin`) out of
  iCloud and device backups. Hex also marks the folder holding it, which in
  VoiceiQ is the App Group's root, with the typing journal, logs and shared
  settings, so that would have left them out of backups too
  (`0015-voiceiq-adaptive-touch-backup.patch`).
- The space bar types its space the moment it is tapped, anywhere in the
  text (`0016-voiceiq-space-bar-types-at-once.patch`). Hex held it back when
  a space or closing mark already followed the cursor, to avoid a double
  space, so between words a tap showed nothing until the next word went in
  (0.9.0). Now "black| fox" reads "black | fox" at once, as on Apple's
  keyboard, and "black cat fox" after "cat". A space held after a word
  picked from the strip mid-text also goes in when space is tapped, as
  a typed space: a quick second space makes ". ", and a mark keeps it. Picks
  and swiped words still hold their own space.
- More fixes to Hex's synced code, from the 0.10.0 review. Return
  hands a backspace-retyped word to Learn how I type only after its
  correction, so a retype that autocorrect then fixed never teaches a fix
  (`0017-voiceiq-return-learns-after-correction.patch`). A swipe loop extends its
  start point's stay only when the loop ends back on that point, and a
  zero-time step no longer counts as a pace for hold detection
  (`0018-voiceiq-loop-times.patch`). A thumb roll over two adjacent keys
  that the decoder reads as no word types the key it went down on, as a roll
  read as a rare word does, instead of nothing
  (`0019-voiceiq-micro-roll-without-readings.patch`).
- Off screen (`viewDidDisappear`), the keyboard closes Hex's emoji panel,
  drops the emoji library, and writes the typing journal and Adaptive touch
  to disk, waiting for Adaptive touch's write to finish (one 1.7 KB file). A
  low-memory warning does the same (`TypingBridge.saveLearning`), since iOS
  may end the extension next.
- VoiceiQ's Dictionary words reach Hex's vocabulary capped at 100; over the
  cap the newest are kept, so a word added from the suggestion strip is never
  the one dropped.
- Hex's in-keyboard dictation, its recording panel and Metal dot scope, the
  style menu, translation and model notices are permanent stand-ins that
  never show (`HexDictationStandIns.swift`). Hex's wording that names its app
  reads "VoiceiQ" (`iOS/Keyboard/Resources/en.lproj/Localizable.strings`).
- Hex's custom vocabulary is VoiceiQ's Dictionary: its words are never
  auto-corrected away, and holding a suggestion adds the word to the
  Dictionary.

Typing goes through `EditController` (`TypingBridge.insertText` and
`deleteBackward`), so undo covers typing, dictation and the edit panel alike.

**Updating Hex's keyboard.** `scripts/sync-hex-keyboard.sh --check` lists
Hex commits not synced yet; `scripts/sync-hex-keyboard.sh [ref]` replaces
everything `iOS/Keyboard/Hex/MANIFEST` lists, applies the patches in name
order and records the commit in `iOS/Keyboard/Hex/UPSTREAM`. Never edit files
under `iOS/Keyboard/Hex` by hand: change the glue, or add a patch made with
`git diff` after editing the synced file. The manifest leaves out the German,
Spanish and Norwegian emoji indexes and every typing model but English
(`es.hextm` is MPL 1.1; the others add about 24 MB).

**Recording strip** (`RecordingStrip`, `LevelWave`). In place of the
shortcut row, at the row's height (the keyboard does not grow): Cancel (x)
at the left end and a red Stop at the right end, where the row's shortcuts
sit otherwise, and between them VoiceiQ's live waveform followed by the
elapsed time. The waveform takes all the room between the buttons, so
nothing covers it, and it does not depend on the time showing. It is the
meeting waveform's own side with no line (`LiveDictationWaveform` in
`VoiceIQCore/Sources/DesignSystem/VQWaveform.swift`, shared with the Mac
pill): 3 pt bars on a 5 pt pitch (`VQWave`) in `VQ.Colors.accent`, each
growing both ways from the middle on the live meeting waveform's scale
(`VQWave.height(rms:)`: −60 dBFS and quieter flat, −15 dBFS full
height, so steady speech stands at about two thirds and louder speech keeps
its shape). A window under a fifth of the height, about −51 dBFS
(`VQWave.silence`), is silence: a small faint 2 pt dot in the middle, the dot row fading
out at the old end and to 35% at the newest, as is a
slot with no bar yet, so the waveform spans its width from the first frame.
The newest bar is at the right edge with no now-dot (cyron removed it from
every waveform, 2026-11-29), older ones scrolling off to the left. The
heights come from each 100 ms metering window's RMS
(`AudioCapturing.onRMS`, published as `DictationCoordinator.micRMS`), not
from the mic level: `AudioLevelCurve` saturates near −21 dBFS and drew
loud speech as a row of equal bars. The DesignSystem folder (VQ tokens and
the waveform) and `AudioLevelCurve.swift` are compiled into the keyboard,
which links only VoiceIQBridge. The waveform has 5 pt above and below it in
the row (4 pt in landscape). The app keeps the heights (`LevelBars`: one
per 100 ms window, unsmoothed as the meeting waveform's, newest 256 kept)
and publishes them as `SharedStore.levelBars`; the keyboard checks for new
ones 30 times a second and redraws when one arrives (under Reduce Motion,
when every bar stands at the latest height, at most twice a second). The
strip keeps Cancel left and Stop right in right-to-left languages too. A
keyboard that appears mid-dictation, after an app switch or after being
hidden, shows the dictation so far instead of starting empty. There is no
live text: the words arrive once the dictation is written. While the text
is written the strip shows only a spinner with "Writing…". The time counts
on its own 0.5 s timer. The keyboard's accent is `VQ.Colors.accent` throughout.
The bars are plain shapes redrawn on a timer: a `Canvas` inside
`TimelineView(.animation)` drew in the Simulator but nothing on an iPhone
(0.6.23).

**Edits and undo.** Every edit the keyboard makes goes through
`EditController`: space, return, delete, paste, cut, and a dictation typed
into the field. It notes the exact text each edit removed and typed; each
undo step keeps the edit that reverses it and the edit that redoes it, so
undo and redo work in fields longer than the text iOS shows before the
cursor. A dictation is one step, a run of deletes is one step, and a run of
spaces and returns is one step. A selection the edit replaced comes back on
undo. Undo is cleared when the text changes outside the keyboard or the
cursor moves, because it replays at the cursor. A keyboard cannot select text
or reach the app's own undo.

**Add to Dictionary.** With Full Access, selecting text in the field shows
"Add “word” to Dictionary" in the suggestion row. The keyboard rereads the
selection after each of its own edits (`EditController.selection`), because
iOS does not report a keyboard's own edits to it. Text selected in another app
or elsewhere on screen is not visible to a keyboard: copy it, and the next
time the keyboard opens it offers "Add copied text to Dictionary", until the
user types or moves on.

**Instances and touches.** iOS makes a new `KeyboardViewController` each
time the keyboard appears. Nothing in the view tree may hold the controller
strongly, and its `deinit` detaches the SwiftUI view, which iOS otherwise keeps
alive through its trait collection; either leak kept every instance until iOS
ended the extension and showed its own keyboard. iOS also drops a keyboard's
touches on fully transparent pixels, so the SwiftUI root has a 1% gray
background.

**Memory.** The keyboard maps Hex's English typing model (`en.hextm`, 3.6 MB)
and loads the English emoji index when the emoji panel opens. Measured in the
iOS 27.2 Simulator (Debug, 2026-11-26): 31 to 37 MB after typing, the 123
layer, cursor control, rotation and the recording strip on the iPhone SE and
17 Pro, peaking at 44 MB with the emoji panel and a slide-to-type word. iOS ends keyboards near 60 to 70 MB.

Before each release, `scripts/keyboard-memory/check.sh` measures it on the
Mac mini and fails over budget (`budget.py`; RELEASING.md, Before any
release). It builds a Release simulator app, makes its own iPhone 18 Pro
simulator with Keyboard Clicks off, turns on VoiceiQ with Full Access, and
types with axe in the repo's field zoo (a `UITextView`; no Safari): 65
characters and a suggestion, 5 slides, 12 dismissals (Home) and reopens,
the emoji panel, a memory warning, more typing. `sample.py` reads the keyboard's `phys_footprint` every ~70 ms. The
measured keyboard process has had no accessibility query: each one loads
about 8 MB of bundles a phone doesn't have (2026-12-04), so the check asks
axe what is on screen only before that process starts and after the run.
The budget: 46 MB steady in every phase but the memory warning's (each dismissal and reopen included), a kernel peak
of 56 MB over the run, and 3 MB kept over 10 reopens. Main at 0.11.0
(2026-12-07) measured 38.7 to 42.6 MB steady (the emoji panel), a 48.4 to
50.8 MB peak and no growth. A session takes about 5 minutes; a run over
budget is run once more, and the check fails only if both are over.

**Learning.** Hex's "Learn how I type" is always on in VoiceiQ, with no switch
(cyron's rule; `0025-voiceiq-learning-always-on.patch` reads it as on whatever
an older build stored): per-key tap offsets, your own words and word-level
fixes (`TypingJournal`, `LearnedWordsStore`) stay on the iPhone, in the App
Group, and it never learns in a secure field or one `TypingJournal.allows`
skips. Nothing is sent anywhere. Settings › Keyboard & Permissions › Typing
erases what it learned (`TypingSettingsCard`), beside Auto-correction,
Auto-capitalization, Slide to type, Key haptics and Number row. The card writes Hex's own keys in
the App Group, which the keyboard reads each time it appears; Hex's other
switches (key colours, emoji shortcodes and its other Labs experiments) keep
Hex's defaults.

In English fields that capitalize sentences, a space after `e.g.` or `i.e.`
leaves the next letter lowercase (`Try e.g. apples`). Tap Shift for a capital.
A newline still starts a sentence. Patch `0028-voiceiq-inline-abbreviations.patch`
keeps this rule across Hex syncs.

**Smart context autocorrect** (Hex's Labs switch, on by Hex's default since
`a70b93f1`; VoiceiQ has no switch). Hex's HexTypingLM-38M, a 37M-parameter
language model trained from scratch on 23 languages, reads the sentence
before the cursor (32 tokens) on the iPhone. With it the keys catch real-word
typos the word pairs in `en.hextm` miss ("how can we fix thus" → "this", "my
moms birthday" → "mom's"): the word just typed is scored in its sentence, and
the word behind it (`RetroactiveWordRepair`) is fixed once the next word
shows it was wrong, if that word ends within 5 s. One Delete, or the strip's revert, takes a fix back, and
it is then left alone for the session. It skips URL, email, web search,
secure and private fields, @mentions, code and anything the host has changed.

The model is not in the app. The app downloads Hex's release
(`HexTypingLM-38M-v1-fp16.zip`, 69,548,524 bytes, pinned by size and SHA-256
in `TypingLMModelStore.release`) from GitHub by itself whenever it is active
on Wi-Fi (not cellular, a hotspot or Low Data Mode), with 300 MB free, on
iPhones with 6 GB of memory or more (`TypingLMHardwareGate`), and resumes a
partial download. It unzips it, writes the tokenizer table, compiles it with
Core ML and marks the folder complete last, in the App Group's `Library/
Application Support/models/typing-lm-v1` (out of backups;
`TypingModelDownload.swift`, adapted from Hex). Settings › Keyboard &
Permissions › Typing shows where it stands, with Download (asks first on
cellular), Cancel, Try again or Remove; Remove keeps the automatic download
off until Download. The keyboard makes no network request: with Full Access,
each time it appears, `TypingBridge` asks `KeyboardNeuralLM` to load what is
there (`.cpuAndNeuralEngine`), off the main thread and only with room to spare
under the keyboard's limit (`TypingLMBudget`: a limit of 131 MB or more, 48 MB
free, 24 MB left once loaded); a memory warning lets it go for five minutes.
Until it answers, and on any iPhone without it, the keys type exactly as
before. Its notes (no text) go to the system log, subsystem
`io.blue.voiceiq.ios.keyboard`, category `typing-model`.

**Shift key targets** (Hex's Labs switch, on by Hex's default since
`a70b93f1`; no switch in VoiceiQ; the name means shifting the keys'
targets, not the Shift key): once Adaptive touch has a profile in use, a touch
near a letter key's border on the letters page is read against your own key
centres (`FullKeyboardEngine.personalKey`), so a thumb that lands just off the
key it meant still types it. The keys drawn don't move. Before a profile,
every touch types the key under it, as before.

**Adaptive touch** (Hex's Labs › Adaptive touch, off by default in Hex) is
always on in VoiceiQ, with no switch (`0011-voiceiq-adaptive-touch-on.patch`).
The keyboard reads your taps against where you actually land on each letter
key, per key size, for auto-correction and suggestions; the keys and their
touch areas don't move. A profile takes 150 labelled taps over 2 sessions
(400 over 3 before Hex `e1f334b4`);
until then Learn how I type's own per-key offsets keep moving the centres, as
before (`FullKeyboardEngine+Keys.swift`, same patch). It learns nowhere a
secure field or one Learn how I type skips would be. Since Hex `e1f334b4` it
learns per thumb: the keys left and right of the keyboard's middle get their
own offsets (left thumb, right thumb), each held within about a quarter of a
key and never pushed closer than three quarters of a key to its neighbour.
It learns only from words the typing model knows, and nothing from a word
that was reverted or backspaced over. Without Full Access it
keeps the averages in memory until the keyboard closes; with Full Access the
keyboard writes them to the App Group (`adaptive-touch-v2.bin`, 1.7 KB) each
time it goes off screen (`TypingBridge.disappeared`). The older profile in
the keyboard's own container is deleted on the first run after this sync, so
Adaptive touch starts learning again from nothing. Erase what it learned
also writes Hex's `adaptiveTouch.resetAt`, so a running keyboard drops older
averages the next time it reads them, and removes the file. An autocorrection undone by deleting it and typing the
word again teaches it nothing from the corrected word (deleting back over it
drops its taps); the retyped word's taps count as typed, as for any word.

**Learning from fixes to dictations.** Always on, with no switch, and also
with Learn how I type off (cyron's call, 2026-11-28). The keyboard follows
each dictation it types in with Hex's `DictationEditTracker`, as Hex's
keyboard does (`DictationLearning`, owned by `TypingBridge`): from the text
around the cursor when it goes in, through every edit by the keys, the edit
panel or the app, for 60 s. A selection counts as text in place, not
deleted (`DictationLearning.context` puts `selectedText` back between the
text before and after the cursor, which both leave it out; Hex's keyboard
doesn't). `KeyboardModel`'s 0.1 s poll ends that window (`onPoll` →
`DictationLearning.tick`) on the text as it was, once typing has paused for
3 s (at most 10 s past the window), so a word being retyped at 60 s settles
whole and a later keystroke belongs to no dictation; a fix made inside the window stands
even if the dictation is deleted later, as in Hex. It also ends when the
keyboard hides or reappears, Send is tapped, the next dictation, its draft or Paste last
goes in (`KeyboardModel.onWillInsertDictation`, before `EditController`
reports the new text as an edit), focus moves to another field (another
`documentIdentifier`; a dictation whose input session UIKit didn't name is
not followed at all), or the field stops being one it may read. A result
typed over a selection, or with Paste last, is not followed: over a selection
there is no clean span to compare with, and Paste last re-types a result that
may already have been followed where it first went in. It needs
Full Access, like everything the keyboard hands the app, and runs only in
fields Hex's journal may learn from (`TypingJournal.allows`: text and web
search fields that allow autocorrect, never a secure field, a password,
code, username, email, URL, card or phone field).

Hex's `DictationEditClassifier` then says what became of it. Each word or
phrase of up to three words you replaced in a dictation you kept, by a
respelling of it (`isPlausibleFix`, the bound the Mac's `EditDiff` uses),
goes to the app as a Dictionary word (`DictationLearning.fix`):

- Read back from the dictation's place in the field (located by Hex's
  anchors, never from the same words elsewhere), from the fix's first word to
  its last, so hyphens and dots inside it stay ("GPT4" → "GPT-4", not
  "GPT 4"). `DictionaryAddition.learnedFrom` is the dictated wording, read
  back from the dictation the same way. A fix that can't be found there, is
  there more than once with the same words around it, or has a symbol right
  against it on either side ("Notepad++", "C#", "@Saran", whose symbols fall
  outside its words), is skipped, and so is one with a comma, a sentence or clause mark or a line
  break between its words on either side, which the Mac splits into separate
  edits (`EditDiff.pieces`).
- `DictionaryAddition.startsSentence` says whether it begins a sentence, as
  the Mac judges it: after `.`, `!`, `?`, `…`, `:` or a line break, after a
  list marker that starts a line, in a quotation opened after a comma. Hex
  drops a capital that starts a sentence; the capital the user left comes
  back. Known difference from the Mac, on the safe side: Hex takes any
  capitalized first word of a dictation for a sentence start, so a fixed
  first word that continues a sentence is marked as one too. That can only
  keep a capital from counting as a name, never learn an ordinary word. At a
  sentence start an ordinary word ("Sory" → "Sorry", but also "Sharon" →
  "Saran", since the spell checker knows "saran") is not learned.

A dictation rewritten (more than half changed), deleted, undone with Undo
dictation or dictated again teaches nothing. The app keeps a word by the
Mac's rules (`DictionaryStore.learn`): not a word the Dictionary has or
already learned from that wording, and not ordinary English (`CommonWords`,
`UITextChecker` on the iPhone; with no English dictionary every word counts
as ordinary, so nothing is learned) unless it is a name replacing wording
that was not ordinary either. It becomes an auto-learned entry
(`source == .auto`, Heard as …), syncs through iCloud and shows in the
Dictionary's Auto-learned section, where swiping it away undoes it.
Auto-learned words are spelling hints only, never replacement rules: later
dictations get them in the writing model's vocabulary
(`AssemblyAITranscriptionService.dictationPrompt`, through
`DictionaryStore.sanitizedVocabulary`, up to 400 by `ranked()`, with
words the user added before auto-learned ones), in the sound-alike spelling
pass when the transcript is tidied on the device
(`CloudTranscriptionService.write`, `SoundAlikeSpelling.apply`). The keyboard’s own suggestions and autocorrect take them too
(`SharedStore.dictionaryWords`). Since Hex `b6766c2c` Hex's keys also take
single-word fixes from its typing journal's dictation records
(`TypingLearning.dictationWords`). VoiceiQ never writes those records
(`TypingJournal.recordDictation`), since its fixes reach the keys through the
Dictionary, so that list stays empty. If autocorrect changes a word you
retyped to fix a dictation, delete back to the word's start and type it
again: space then keeps it (backspace-retype undo), and the fix is learned
if it stands when the edit window ends. See [PRIVACY.md](PRIVACY.md).

**Tests.** `KeyboardTests` (in the `VoiceIQiOS` scheme, hosted by the app so
the embedded keyboard's typing model loads) compiles the keyboard's sources
and Hex's against fake text fields: undo and redo of a dictation and deletes,
typing over a selection, word and line steps, an edit by the app dropping
undo, and spellings with inner capitals at a sentence's start, typed and
swiped through the real keys (`SpellingCaseTests`, which also checks that
return leaves a dictation's last word as dictated, and that Hex's
previous-word repair never changes a dictated word at return and can be
undone with one backspace at space), which fixes to a dictation are handed
over to learn (`DictationLearningTests`), and the draft swap with its check
against hosts that refuse the insert, rewrite their text, upper-case it,
report 100 characters or delete by scalar (`DraftCheckTests`,
`KeyboardDraftTests`, `HostField`). `DraftPlacesTests` in `VoiceIQCore`
covers when a place skips drafts.

The earlier typing keyboard and the keyboard's Ask and Translate modes were
removed on 2026-11-22 (`activities/2026-11-22-mini-keyboard.md`); Hex's
keyboard came back in its place on 2026-11-26
(`activities/2026-11-26-hex-qwerty-keyboard.md`).

### Dictionary

Settings › Dictionary matches the Mac: search, add with "Write it as" and
"Heard as" labels that stay beside the fields, separate
Dictionary and Auto-learned sections (auto-learned words come from edits to
dictations on the Mac and in the keyboard),
a Prioritized label, swipe right on a word to prioritize it and left to delete it, and CSV import and export from the ⋯ menu. Import reads the file in place, coordinated, so a CSV in iCloud Drive that isn't downloaded yet, or on another file provider, is fetched first.

**iCloud sync.** The dictionary is the same on the Mac and the iPhone, with no
setting. `DictionarySync` (VoiceIQCore) keeps the whole dictionary as one iCloud
key-value storage value, `dictionary.v1`, in the store both apps share
(`com.apple.developer.ubiquity-kvstore-identifier` = `G8K3545FJ2.io.blue.voiceiq`).
Every local edit and every change from iCloud merges the two copies with
`DictionarySnapshot.merge` and writes the result to both sides:

- each entry carries `updatedAt`; the newer version wins. Local edits and
  deletions use the clock or, if it hasn't advanced, the next representable
  time after that ID's last known edit or deletion. Unchanged words keep
  their stored times. Independent edits made before either device syncs
  still depend on the two clocks;
- deletions are kept as tombstones for 180 days, so an older copy on another
  device does not bring a deleted word back;
- the same word added on two devices becomes one entry (the older one,
  starred if either was).

**Unreadable entries.** An entry this build can't read is skipped, locally
and in the iCloud copy, and the rest of the dictionary is kept; missing or
unreadable iCloud tombstones read as none. A `source` from a newer build
reads as `manual` and is saved back as it was written. When an entry is
skipped, or the stored dictionary isn't a list at all, `DictionaryStore`
copies the stored value to the `dictionaryEntries.unreadable` default before
the next save replaces it; a backup already there is never overwritten.

### Writing rules sync

The built-in writing rules (`PromptV1.rules`) ship with the app and are
not shown or editable, so an update changes them on every device. Settings
shows only "Custom rules", which the dictation prompt appends after the
built-in rules. The custom rules are the same on the Mac and the iPhone,
with no setting. `WritingRulesSync` (VoiceIQCore) keeps them as a second
value, `writingRules.v2`, in the same key-value store. The value is the
custom rules text (absent when there are none) and when it was last edited.
The newer edit wins (`WritingRulesSnapshot.merge`); clearing the rules is an
edit too, so it clears them on the other device.
`SettingsStore.setCustomWritingRules` stamps an edit only when the text
changes. Rules that were never stamped count as the oldest edit; when two
such copies meet, custom rules win over none.
While iCloud shows no value, only an edit made just now is uploaded, unless
the store holds `writingRules.v1`, which older builds wrote only after
comparing with iCloud or after an edit on that device: until
its first download finishes a device sees no value even when iCloud holds a
newer one, and writing an older copy then could replace it. An older copy
goes up once the stored value can be compared, or with the next edit.
Builds before the split kept the full editable rules in `writingRules.v1`;
new builds never read it. On first launch,
`FormattingSettingsMigration.splitWritingRulesOnce` turns a saved full copy
into custom rules: it drops every line of any earlier default and keeps the
rest. The edit time moves to the new key even when nothing is left, so a
reset still counts as the newest edit.
The value is capped at 64 KB so the dictionary keeps most of the 1 MB store.

### Settings sync

The user's settings are the same on their Macs and iPhones, and a reinstall
gets them back, with no setting. `SettingsSync` (VoiceIQCore) keeps each
shared setting as its own value in the same key-value store,
`settings.v1.<key>`: its value (absent when it is back to the default) and
when it changed. The later change wins per setting, so edits to two
different settings on two devices both survive.

Shared (`SharedSetting`):
- both apps: tidy style, dictation language, provider, and Live or Standard separately for AssemblyAI and Gemini;
- Mac only, between the user's Macs: the resting dot, hiding the pill from
  screen sharing, sounds and their volume, muting other audio, Press Return
  after paste and its apps, copying recovered text, meeting detection, the
  meeting owner's name and meeting summary length;
- iPhone only, between the user's iPhones and iPads: how long the mic stays
  ready, the Live Activity, and the keyboard's switches (auto-correction,
  auto-capitalization, slide to type, haptics, number row, learning how you
  type), which live in the App Group.

Retired (`SharedSetting.retired`): Voice isolation (`voiceIsolation`), removed
in 0.12.0. On every launch, `SettingsSync.start` deletes the local value.
Outside test mode, once iCloud's first download is proved (at start, or when
the first download arrives), and again on every later iCloud change, it
writes `settings.v1.voiceIsolation` as the default, stamped now (or just after the value it replaces, when that device's clock is ahead), unless iCloud
already holds the default (`SettingsSyncPlan.retirements`). Before that proof
it writes nothing: its own write would pass for the download on the next
launch. A device still on an older build takes the newer default and turns
Voice isolation off. It does not sync its own value back, and updated builds
never read the key.

Writing rules and the Dictionary, prioritized words included, have their own
values (above). The app syncs the saved choices, never the route a device
uses while a key is missing. Provider approval and writing model stay
on each device. Retention (how long audio and dictations are kept) is per device
too, so a change on one device never deletes History or audio on another.
Also per device: the microphone, the dictation key and shortcuts,
the pill's place, settings that need a permission on that device (calendar,
screen text, pausing media), the Markdown folder, agent access, onboarding
progress, provider consent (in the Keychain) and debug switches.

When a Mac first shares a previously local preference such as summary length,
its old choice starts at `distantPast` unless the Mac recorded a pending edit.
This keeps an upgrade from overwriting a newer choice on another Mac.

`SettingsSync` keeps a record of the last reconcile in the app's defaults
(`settingsSync.ledger`). A shared setting whose stored value differs from the
record changed on this device and is stamped with the time, or just after the
time of the value it replaces when this device's clock is behind. A defaults
write counts only when a shared setting changed, so no setter has to call the
sync; the change goes up once nothing has changed for a second
(`settleDelay`), so a slider drag or typing a name is one iCloud write. The
iPhone also reconciles when it comes to the front.

A change is stamped with the time it was last seen, kept in
`settingsSync.changedAt` until the reconcile that uses it, so a change from
another device during the wait still wins if it is later, and a quit during
the wait keeps the real time. Quitting or going to the background syncs a
waiting change at once (`SettingsSync.flush`).

Until iCloud's first download is known to have finished, only edits made
since this launch go up. That proof is a change from iCloud whose value is
readable here (not a quota violation), or a VoiceiQ value (Dictionary, writing rules or
settings) already in the store when the sync starts, before this launch's
syncs write anything. It is proved again on every launch and never stored,
because a restore from a backup brings the defaults back but not iCloud's
store. A record restored from a backup, or an update's settings, waits for
it, so it never replaces a newer value iCloud has not shown yet. Known gap:
values this install wrote in an earlier launch that ended before its
download (offline, or quit within seconds) also count as proof. A switch to
another iCloud account starts over the same way: the proof is cleared, and
only edits made after the switch go up until a value of the new account is
readable here.

A value in iCloud of a type this build cannot store (a later build changed
that setting's type) is neither stored nor recorded. While it is the newer
value, this device's value does not go up over it; an edit made here later
is newer and does.

- First launch after a reinstall, or on a new device: the sync starts before
  onboarding. Settings nothing has set are not written, so iCloud's values
  fill them in and defaults never overwrite a restored value; a choice made
  in onboarding is newer and stays. A write before iCloud's first download
  replaces only the settings this device changed, which are the newest.
- Updating an install that finished onboarding to the first build with
  settings sync: every setting, set or not, counts as the oldest change, and
  where both devices have one each keeps its own. Updating changes nothing,
  and the next edit of a setting on either device syncs it. Settings that
  were unset never go up: absent already means the default.
- iCloud off: the settings stay on the device and sync once iCloud is on.
- Test mode (`DebugDisableCloudSync` or `DebugDataFolder`) never starts it.

### History sync

Meetings sync the same way, also with no setting; see MEETINGS.md, Sync
through iCloud. Mac meetings show under Notes on the iPhone with their
chat, and questions asked on either device appear on both.

History's final text is the same on the Mac and the iPhone, with no setting.
`HistorySync` (VoiceIQCore) keeps one `Dictation` record per finished
dictation in the `History` zone of the private CloudKit database of the
container both apps share (`iCloud.io.blue.voiceiq`), through `CKSyncEngine`.
A record holds the final text (`displayText`: the cleaned text, or the raw
transcript when nothing was cleaned), the start time, the length, the app
name, the device name and the status. Audio, the "As heard" transcript,
errors and token usage stay on the device that dictated.

- A dictation is uploaded once its status is final (`inserted`,
  `copiedToClipboard` or `recovered`; `HistoryStore.pendingUploads`).
  `cloudSyncedAt` on the row marks it as uploaded. A Retry that changes the
  text or status clears it, so the row uploads again over the same record:
  CloudKit answers the first save with `serverRecordChanged`, and the engine
  saves our fields on the server copy it returned. The other device replaces
  its copy's text.
- Rows from the other device arrive with `origin` (its name) and no folder.
  History shows them like any other dictation; the detail view says
  "Dictated on <device>". They have no Retry and no "As heard".
- Deleting a row (swipe, Discard, Delete All) deletes its record, and the
  other device removes its copy, folder included. The retention purge is
  local and leaves iCloud alone, so an old dictation purged on the iPhone
  stays on the Mac.
- Signing out of iCloud removes the other device's rows and forgets which
  local rows were uploaded; signing in again uploads them. A deleted zone or
  a switched account does the same and starts over.
- The engine's state lives in `history-sync-state.json` next to
  `history.sqlite`. `refresh()` fetches on every return to the foreground,
  because a suspended app receives no push.
- On the Mac, Debug builds have no container entitlement, so `HistorySync`
  checks `com.apple.developer.icloud-container-identifiers` at launch and
  stays off without it. Release builds need the Developer ID profile with
  the container (see RELEASING.md).

iOS delivers no iCloud change while the app is suspended, so the app also
merges when it becomes active (`DictionaryBridge.appBecameActive`). Without an
iCloud account the dictionary stays local and uploads once one is signed in.
Key-value storage holds 1 MB; a dictionary over 900 KB stays on the device and
the session log says so.

**Adding from the keyboard.** When text is selected in the field the keyboard
is typing into, the keyboard shows "Add “…” to Dictionary" in the suggestion row
(or "“…” is in your Dictionary"). A keyboard can see only its own field, so
text selected anywhere else (a web page, a message) comes in through the
clipboard: after a copy, the next time the keyboard opens it shows "Add copied
text to Dictionary" with the system paste button, which reads the clipboard
without a paste prompt. The offer ends, for that copy, as soon as the user
types, moves the cursor, dictates or goes to another field: any of the
keyboard's own edits (`EditController.willEdit`), or a host report of text,
selection or field other than the one read when the keyboard appeared
(`DictionaryOffer.hostChanged`). A mic tap, a draft and a typed result
end it too: they reach the field without `EditController`. Only one line of 1–60 characters is accepted, the
dictionary's own limit. Results VoiceiQ itself put on the clipboard are not
offered (`SharedStore.appPasteboardChangeCount`).

The keyboard queues the word in the App Group (`SharedStore.dictionaryAdditions`,
keyboard-written) and pings `DarwinNotifier.Name.dictionary`; the app adds it
(`DictionaryBridge`), remembers which queued IDs it handled in its own
defaults, and publishes the lowercased word list back
(`SharedStore.dictionaryTerms`, app-written) so the keyboard knows what is
saved. A word queued while the app is suspended is added when the app next
runs. Everything needs Full Access.

## Feature parity with macOS

| macOS | iOS |
| --- | --- |
| Dictation key, hands-free | Mic button in the keyboard |
| Pill | Keyboard status plus Dynamic Island |
| AX and paste insertion | `textDocumentProxy.insertText` |
| Paste last | Paste last |
| Provider key | Required for cloud features. Settings › Provider keys shows a consent sheet. The key syncs with the Mac through iCloud Keychain (`KeychainStore`, access group `G8K3545FJ2.io.blue.voiceiq.keys`) and shows on the other device within about 15 seconds of arriving; a synced key is used only after consent on this device, a device-only Keychain marker. The key card shows an SF Symbol tile (`BrandTile`) |
| History stats: words, dictations, WPM, audio time, time saved, day streak, with a period menu | Statistics (`StatsView`), opened from the row above History's days or from Home's stats grid. Same `HistoryStore.stats(period:)` and the same remembered period (`historyStatsPeriod`); the Mac's streak tooltip (longest streak, active days) is a line under the tiles. Home's grid shows all time |
| Dictionary with search, CSV and Auto-learned | Same, synced through iCloud, plus adding a selection or a copied word from the keyboard, and words learned from fixes to dictations in the keyboard |
| Custom rules; spelling from the region | Same: custom rules in Settings › Dictation, spelling from the iPhone's region |
| `[transcription] timing:` and `[session] timing` debug log lines | Same lines, in the app's debug log file |
| Microphone picker | Microphone: Automatic, iPhone or Bluetooth (see the voice session section) |
| History, retry, crash recovery, retention | Same. The detail shows Pipeline, the seconds from Stop to the text being ready (`DictationRecord.pipelineSeconds`, as on the Mac; absent for dictations synced from the Mac), the cost and one row per stage and model (stage, model, call count when above one, summed cost; `UsageLine.lines` over `UsageStore.records(forSession:)`), and Copy turns into "Copied" with a checkmark and a success haptic for 1.5 s |
| Cost for AssemblyAI (plus Gemini, OpenAI, ElevenLabs or Claude while History has calls booked to them), periods and Detailed | Same, hidden from Settings while no AssemblyAI key is stored |
| Advanced: Writing model | Same, plus the session log |
| Language picker in Settings › Dictation | Same, in Settings › Dictation |
| Screen context | Not on iOS: an app cannot capture other apps' screens (`PlatformStubs+iOS.swift`) |
| Text around the cursor sent with each dictation | Same, from prose fields: the keyboard sends it with Dictate and Stop (`KeyboardCommand.surroundingText`) |
| Learning from your edits | Same rules, from the keyboard: a misheard word you fix in a dictation becomes an auto-learned Dictionary word (`DictationLearning`), always on |
| Call detection, names read from the call screen | Not on iOS: an app cannot see other apps' microphone use, screen or windows |
| Mute other audio, pause Music and Spotify, sounds, resting indicator, hide pill from screen sharing, copy recovered dictations | Not on iOS |
| Shortcuts (Paste last transcript, Meeting recording) | Paste last in the keyboard; Record in Notes |
| Not on the Mac | Keep mic on after dictating, Action Button |

## Building

```bash
./scripts/build-ios.sh                              # Simulator, ad-hoc signed
./scripts/build-ios.sh DEVICE=1 DEVELOPMENT_TEAM=XXXXXXXXXX
```

A device build needs the App Group from `project.yml` registered for all
three bundle IDs under your team.

### Apple Developer setup

The team needs the App Group, three App IDs with App Groups enabled and
assigned, an App Store profile for each App ID (named as in the
`PROVISIONING_PROFILE_SPECIFIER` settings in `project.yml`), an Apple
Distribution certificate, and an App Store Connect app record.

If a capability changes, the three profiles are invalidated and must be
regenerated in the portal under the same names.

### TestFlight

```bash
./scripts/release-ios.sh                # test, archive, verify, upload with asc
                                        # (on main, also the public group)
UPLOAD=none ./scripts/release-ios.sh    # stop before the upload
```

The steps, the one-time asc and signing setup, and the Xcode upload fallback
are in [RELEASING.md](RELEASING.md#iphone-testflight). `ITSAppUsesNonExemptEncryption`
is `false`, so builds skip the export-compliance question.

## Known limits

- The host-app resolver, the arbiter swizzle and `AppLauncher` are private
  API. App Review may reject them; if it does, delete `HostArbiterActivation.m`
  (the resolver returns nil) and make `AppLauncher.open` return false. Both
  fall back to return URLs and the swipe-back screen. `AppLauncher` is
  verified in the simulator only so far.
- iOS ends a Live Activity after eight hours. The session stays up, and the
  next mic tap bounces once to start a new activity.
- The orange mic dot shows for the whole warm window after a dictation.
- The Action button control needs iOS 18 and Live Activities turned on.
- On an iPad with a keyboard case, a dictation lands on the clipboard, not in
  the field: iPadOS hides third-party keyboards while a hardware keyboard is
  attached, so nothing can type it in place.
- The first dictation after a cold start costs one trip to the app.
- A keyboard cannot recognise a field it has left. After Stop, a new input
  session gets an offer, even if the user returned to the original chat.
  A marked draft left behind is never followed by a second automatic copy.
- An address, code or number field gets its text typed only when Stop was
  tapped in it and the keyboard never left. After a return it gets the offer.
- A field that the user edited while the text was being written no longer
  matches, so the result is offered through Paste last and not typed.
- Background recording across an app switch, the Live Activity buttons in
  the Dynamic Island, and Copy from a locked phone are verified in the
  Simulator only. The Simulator has no real microphone, no jetsam and no
  Dynamic Island hardware.
- Keys make no sound and no haptic tap: neither worked reliably from the
  extension, so both were removed (2026-10-30).
