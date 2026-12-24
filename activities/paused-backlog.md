# Backlog after the 0.24.0 pause

Development paused at 0.24.0 (111) on 2026-12-16 and resumed on 2026-12-17, when cyron said "start the work". This file now tracks who owns each item.

## Needs cyron's devices

- Three real dictations with Neutral voice on. A paid writer is needed to see a rewrite.
- Hardware mic mute in meetings.
- Real headphones with "Only on speakers".
- Settings sync from Mac to iPhone.
- Live and Standard on his saved settings, now that Standard is the default.
- The MacBook's mic key (#408), which hasn't been pressed on real hardware.
- Dictating into Apple Screen Sharing: check whether VoiceiQ types a bare "v" instead of pasting. The fix (Hex 5c6f2282) is deferred until this reproduces, because the Mac mini has no isolated GUI session. Microsoft's Windows App and Remote Desktop already get paced typing.
- A Slack huddle compared with a Slack audio clip: only the huddle should be offered as a call. Slack isn't installed on the Mac mini.
- FluidAudio 0.18.8 Nano INT8 on a real iPhone: model size, speed, and dictation accuracy. A14 phones stay on v4.
- A mic on input 2 or later of an audio interface with 3 or more channels (#459, #460, #461): keep input 1 quiet and dictate through input 2 or later, checking the meter and the inserted words. Then record a Mac meeting with only input 2 active, and check that your speech is labelled local and the call's speech remote.
- An inverted mic pair on a real interface (#460): dictation stays steady, with no clicks.
- An interface that loops remote playback back into its first input (#461, Neon's caveat): in a Mac meeting, check that the call's audio doesn't show up as local speech while you pause.

## Known issues (in the 0.23.0 notes)

- A quote or comma right before the stop phrase may be removed.
- When the pointer leaves the pill and comes straight back, its controls sometimes don't reopen.

## Parked work

- #430, the writer rule for nonsense words: dropped. cyron said to remove it. Its branch at 95a54e62 stays only as a record.
- #423, quote trimming around the stop phrase: restarted in the Hex Labs thread (T-01a2759d-708f-7027-b685-92a1ae40dcaa) from the simpler rule. Strip only the matched command and its own quotes, and never touch the body's punctuation. The old branch at bc5b6e35 and #421's cases are reference only.
- The pill controls not reopening when the pointer comes straight back: next in the Hex Labs thread, after the quote fix.
- The release path:
  - GitHub's xcode-27 runners stalled from 15 Dec, so 0.23.0 and 0.24.0 were built on the Mac mini.
  - The Mac mini's App Store Connect key once failed upload-record creation with "credentials missing or invalid". The next try worked.
  - Apple's beta review submission limit allows one waiting review at a time.

## Upstream watch

The Hex and FluidVoice watch keeps its findings in its own [backlog](https://ampcode.com/artifacts/upstream-watch-backlog-c94ec6b5-f58f-4c59-9474-6f4d2e648138), not in this file.

## Deferred Neon reviews

The deferred reviews run on 20 Dec. Their High and Medium findings are fixed, by the owning thread where there is one, and shipped in a follow-up release.

## Upstream watch items in progress

- Generic keyboard showing on iPhone: T-6f22ceb7-deb9-43af-a189-d7ff6e8890d2.
- Dictation pasting off Universal Clipboard: T-01a28495-4e73-71e2-b69c-8b3ae2c0419a.
- Right-click word fix in meeting transcripts: T-01a28495-61f9-7795-8799-f88cabfd85e8.
- Quiet dictations that Live heard: T-01a28495-7b2a-73c6-b687-748383816cab.

## Neon 21 Dec, group 1 (86/100)

The JSON is ~/agy-reviews/voiceiq-c54f-dec21-g1.json on BlueLobster.

- #434, Medium: in Gemini Live, an ACTIVITY_END with no transcript followed by ACTIVITY_START keeps the failed stream running. Sent to T-b437f589. Its Low (an empty Verbatim final leaves the turn pending) goes with it.
- #432, Low: changing the mic exclusion during dictation applies only from the next session.
- #433, Low: the iOS Keys card goes stale when the source is unset and the provider, key or consent changes.
- #440, Low: `She said "yes." Finish now."` loses the body's closing quote. Sent to the Hex Labs thread.

## Neon 21 Dec, group 2 (93/100, passed)

The JSON is ~/agy-reviews/voiceiq-c54f-dec21-g2.json on BlueLobster. #443 is clean.

- #435, Low: without keystroke permission, a focused field can reach cloud writing before the paste fails. Guard mayPost first and show the refused notice.
- #435, Low: multiline fields with CRLF skip copy verification or lose line breaks. Normalize newlines first.
- #435, Low: AZERTY ⌃⌥M and Dvorak letters are rejected as shortcuts. Validate against the active layout.
- #438, Low (pre-existing): restoring concealed or auto-generated pasteboard items without TransientType can allow sharing. Restore all three marker types as currentHostOnly.

## Neon 21 Dec, group 3 (82/100, blocked)

The JSON is ~/agy-reviews/voiceiq-c54f-dec21-g3.json on BlueLobster.

- #436, Medium: in Neutral voice, several expansions in bridged non-ASCII text can use stale indices. Its Low: '90s or 'til can hide later prose. Sent to the Hex Labs thread.
- #441, Medium: a dismissal or memory warning during a keyboard warm-up sleep can still start work on wake. Sent to T-6f22ceb7.
- #442, Medium: a lone leading CR or LF misses CSV formula escaping. Its Low: a summary starting with a newline falls back to the generic import. Sent to T-55d0be4b.
- #439, Low: switching straight to another word can reuse the previous word's popover state. Sent to T-01a28495-61f9.

## Next patch (0.25.2)

It ships when the four Medium fixes have merged: #434 (Gemini Live), #436, #441 and #442. Any Lows that are fixed by then go with them. Each fix gets its own Neon review, now that the quota is back.
- #446 (the #434 Gemini Live fix) passed Neon at 94 on be29bd66, with both #434 findings closed. New Low: a blank Verbatim final before ACTIVITY_END, with no start or interim first, leaves the turn ended (GeminiLiveTranscription.swift:81–85). It goes in a follow-up PR from T-b437f589.
- #444 (the #440 quote fix) scored 82 on pass 1 at 248f7a36 and is blocked. The original case is fixed. New Medium: `Ask the bosses' finish now.'` loses the possessive apostrophe. New Low: a closing quote with no space before the command is lost. Pass 2 comes after the #436 fix and is the last one. If it fails, #444 is closed and the case becomes a known issue. 0.25.2 doesn't wait for #444.
- #448 (the #436 Neutral voice fix) scored 78 on pass 1 at 20f9896f. Both #436 findings are closed. A new Medium came from the clipping branch added for the Low: Neutral voice edits text that really is quoted (`She said ‘cause we’re friends’ and left.`). The release owner's decision: cut #448 back to the stale-index fix alone before its last pass. The '90s/'til Low stays open for a later PR. If pass 2 fails, #448 closes and 0.25.2 ships without it.
- #449 (the #442 Granola fix) scored 82 on pass 1 at 0d3553f0. Both #442 findings are closed.
  - New Medium: a summary ending in `Note\r` before Decisions fuses the CR with the separator, so import loses the structure.
  - Low: a test that crosses UTC midnight checks the wrong row.
  - Decision: if #449 introduced the Medium, cut back to the escaping fix alone. Otherwise fix it with Unicode-scalar matching. Pass 2 is the last one.
- #444 closed after two Neon passes (82, then 84). Its branch is kept at ae97c741. Pass 2 closed the original #440 case and both pass 1 examples. It still has a Medium, where CJK quotes around the stop phrase hit the possessive heuristic (`她说'好。'停止。'`), and a Low, `She said 'the 90's.' Finish now.'`. A fresh PR can start from ae97c741: exclude ideographs and Kana, and skip apostrophes between a digit and a letter. Known issue in 0.25.2.

- #459 (multi-input dictation) passed Neon at 93. Two Lows were raised on the second pass: the level-weighted mix may raise background gain, and the inverted-copy fallback may flip polarity. They go to the Hex Labs thread as a follow-up. Meetings still record only channel 0.
