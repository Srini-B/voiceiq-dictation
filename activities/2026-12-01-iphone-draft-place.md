# 2026-12-01: What names a place, for keeping draft failures per place

## Why

The goal changed: where the draft cannot work, the keyboard types no draft
and the written text goes in once, and what it learns must be kept per
place (a site, a field), never per app. This round measures what a keyboard
can read that names a place more narrowly than the host's bundle ID, whether
public callbacks carry what the private push hook carries, how the nudge
moves over a cluster, and whether the nudge is visible. Measurement only:
Debug Simulator build, the shipped keyboard is unchanged.

## Setup

iOS 27.0 Simulator, new device with no Apple ID, deleted afterwards. Same
probe, zoo and page as rounds 1 to 6. New:

- Probe op `place` (`DraftProbe.swift`, `VIQProbeFlatten` in
  `DraftProbeRuntime.m`): every public trait read by KVC on the proxy; the
  controller's KVC readings; and every ivar, followed to depth 7, under the
  proxy (`_UITextDocumentInterface`, which holds `_controllerState`), the
  last `_UIInputViewControllerState` the host pushed, and the input view
  controller (depth 3, views skipped). Union ivars (bit fields) print as hex.
- `scripts/draft-probe/round7.py`: `dump`, `diff`, `search`, `callbacks`,
  `cluster`. `nudgevideo.py` and `caretframes.py` for question 6.
- Distinct page fields: `name="name-<id>"`, `placeholder="Placeholder <id>"`,
  title `Draft probe <field> <host:port>`. Zoo fields: accessibility
  identifier `zoo-field-<kind>`, label `Label <kind>`, placeholder
  `Placeholder <kind>`; kinds `textView2` and `textField2` differ from
  `textView` and `textField` only in those. A `refocus` host action (zoo:
  resign and become first responder; page: blur, then the script taps).
- The full dumps, 21 of them, are in `2026-12-01-iphone-draft-place-dumps.json`
  (the XPC connection internals under `_responseDelegate._connection` left
  out: pointers and class caches only).

What the host sends is small. The pushed `_UIInputViewControllerState` has
five ivars: `_documentIdentifier`, `_documentInputMode`, `_documentState`
(`TIDocumentState`: context before and after, marked and selected text, two
ranges), `_needsInputModeSwitchKey`, and `_textInputTraits`
(`TITextInputTraits`: `_mask` and `_auxMask` bit fields,
`_allowsTextAnimationsType`, `_recentInputIdentifier`, `_textContentType`,
`_version`). Nothing else under the proxy or the controller comes from the
host apart from the XPC connection.

## 1. The site or page of a web field

Dumps with the keyboard up in the plain textarea at `http://127.0.0.1:8765`,
`http://localhost:8765`, `http://127.0.0.1:8766`, in the zoo's `WKWebView`,
and the `controlled` textarea and the `input` on the first origin.

| Comparison | Readings that differ (pointers, connection UUIDs and `documentIdentifier` aside) |
| --- | --- |
| 127.0.0.1:8765 against localhost:8765 | none |
| 127.0.0.1:8765 against 127.0.0.1:8766 | none |
| Safari textarea against zoo `WKWebView` textarea | none |
| textarea against `controlled` textarea | none |
| textarea against `input type=text` | none |

Search of every dump for `127.0.0.1`, `localhost`, `8765`, `fields.html`,
`Draft probe` (the title), `name-textarea` and `Placeholder`: no reading
holds any of them (the only hit is the key `controller._viewConformsToRemotePlaceholder = NO`).
`_textInputTraits._recentInputIdentifier` and `_textContentType` were `nil`
in every web field. The public traits of all web fields: `autocapitalizationType 2`,
`autocorrectionType 2`, `smartQuotesType 2`, `smartDashesType 2`,
`smartInsertDeleteType 2`, `spellCheckingType 0`, `keyboardType 0`,
`keyboardAppearance 0`, `returnKeyType 0`, `textContentType nil`;
`_textInputTraits._mask = 0xa800000a`, `_auxMask = 0x0`.

So a keyboard cannot read the site, page or field of a web field: no reading
tells two origins or two fields of one page apart. `inlinePredictionType`,
`writingToolsBehavior`, `conversationContext`, `passwordRules`,
`mathExpressionCompletionType` and `allowedWritingToolsResultOptions` are
not readable on the proxy (KVC: not key value coding-compliant).

## 2. Two native fields of one app

| Comparison | Readings that differ |
| --- | --- |
| zoo `textView` against `textView2` (only label, identifier differ) | none |
| zoo `textField` against `textField2` (only placeholder, label, identifier differ) | none |
| zoo `textView` against `textField` | `proxy._controllerState._textInputTraits._auxMask` `0x0` against `0x1` |
| zoo `textView` against Safari textarea | `_textInputTraits._mask` `0xa8001002` against `0xa800000a`; `public.autocorrectionType` `0` against `2`; `public.keyboardAppearance` `2` against `0` |
| Messages compose, conversation 1 against conversation 2 | none |
| Messages compose against Messages search | `_mask` `0xa8001442` against `0xa8819006`; `_auxMask` `0x0` against `0x1`; `public.autocorrectionType` `0` against `1`; `public.enablesReturnKeyAutomatically` `0` against `1`; `public.returnKeyType` `0` against `6`; compose pushes a `_documentInputMode` (`UIKeyboardInputMode`, `identifier en-US`), search pushes `nil` |
| Reminders title, Contacts or Calendar notes | not measured: the probe could not bring the VoiceiQ keyboard up in Reminders' new reminder ("keyboard did not appear", twice); Contacts and Calendar not tried for time |

So within an app, only the field's traits differ, and only between fields
of different kinds (text view against text field, compose against search).
Accessibility label, identifier and placeholder reach the keyboard nowhere;
two Messages conversations look the same.

Raw key paths of the readings that tell any places apart:
`proxy._controllerState._textInputTraits._mask`,
`proxy._controllerState._textInputTraits._auxMask`,
`proxy._controllerState._documentInputMode` (present or `nil`), and the
public traits `autocorrectionType`, `keyboardAppearance`,
`enablesReturnKeyAutomatically`, `returnKeyType` (the mask packs these and
the other traits).

## 3. Stability

| Field | Same field, focused again | Relaunch | Dark appearance |
| --- | --- | --- | --- |
| zoo `textView` | identical, twice (`refocus`) | identical | identical (`keyboardAppearance` stays `2`, `_mask` `0xa8001002`) |
| Safari textarea (127.0.0.1) | identical once; the first refocus did not bring the keyboard back (command timed out) | identical (page opened again) | identical (`keyboardAppearance` stays `0`, `_mask` `0xa800000a`) |
| Messages compose | not measured | identical (two opens, two conversations) | not measured |

Every trait reading was stable. `documentIdentifier` changes on every focus,
as known.

## 4. Public callbacks against the private push

`setMarkedText("abc")`, 500 ms, `insertText("XYZ")`, 150 ms sample, then
-1 and +1 each alone in a turn 300 ms apart. ms from the command's start;
push time is arrival on the XPC queue, callback time is the main thread.

| Host | Push (before\|after) | `textDidChange` after it | Public context inside `textDidChange` |
| --- | --- | --- | --- |
| zoo:textView | 1129 ms `'Hi XY'\|'Z'` | 1130 ms (+1) | `'Hi XY'\|'Z'`: equal |
| zoo:textView | 1435 ms `'Hi XYZ'\|None` | 1436 ms (+1) | `'Hi XYZ'\|None`: equal |
| safari:textarea | 1089 ms `'Hi XYZ'\|None` (stale) | 1091 ms (+2) | `'Hi XYZ'\|None`: equal |
| safari:textarea | 1102 ms `'Hi XY'\|'Z'` | 1113 ms (+11) | `'Hi XY'\|'Z'`: equal |
| safari:textarea | 1393 ms `'Hi XY'\|'Z'` | 1394 ms (+1) | equal |
| safari:textarea | 1399 ms `'Hi XYZ'\|None` | 1400 ms (+1) | equal |
| safari:controlled | 1098 ms `'Hi XYZ'\|None` | 1099 ms (+1) | `'Hi XYZ'\|None`: equal |
| safari:controlled | 1112 ms `'Hi XY'\|'Zabc'` | 1133 ms (+21) | `'Hi XY'\|'Zabc'`: equal |
| safari:controlled | 1405 ms `'Hi XY'\|'Zabc'` | 1406 ms (+1) | equal |
| safari:controlled | 1412 ms `'Hi XYZ'\|'abc'` | 1412 ms (0) | `'Hi XYZ'\|'abc'`: equal |
| zoo:refusing, middle, refused insert | 546 ms `before='Hi ' marked='abc' after='there'` | 547 ms (+1) | `'Hi '\|'there'`: equal |
| zoo:limited, middle, refused insert | 534 ms `before='Hi ' marked='abc' after='there'` | 535 ms (+1) | `'Hi '\|'there'`: equal |

Every push was followed by exactly one `textWillChange` and one
`textDidChange` within 0 to 21 ms, and the public context inside
`textDidChange` equalled the pushed text every time. Inside
`textWillChange` the public context is the state before the push. No
`textDidChange` came without a push. The public readings do not show
`markedText`; the refused push's `marked='abc'` is visible only privately,
but the refusal shows publicly as a `textDidChange` with no edit of the
keyboard's own pending.

Public context 150 ms after the insert, no nudge: `'Hi '|'there'` after the
refused insert (zoo:refusing, zoo:limited), against `'Hi XYZ'` in
zoo:textView, safari:textarea and safari:controlled.

## 5. The nudge over a cluster

`setMarkedText("so long")`, 500 ms, `insertText(written)`, 400 ms, then -1
and +1 each alone in a turn 300 ms apart.

| Host | Written text ends in | Caret before and after the nudge | Pushes |
| --- | --- | --- | --- |
| zoo:textView | `👋` | 13 and 13 | only one: `332ms 'Hi so long 👋'\|None` (no push after -1) |
| zoo:textView | family emoji | 22 and 22 | only one: `327ms 'Hi so long 👨‍👩‍👧‍👦'\|None` |
| zoo:textView | `வணக்கம்` | 18 and 18 | `10ms 'Hi so long வணக்கம'\|'்'`; `338ms 'Hi so long வணக்கம்'\|None` |
| zoo:textField | `👋` | 13 and 13 | only one: `333ms 'Hi so long 👋'\|None` |
| zoo:textField | family emoji | 22 and 22 | only one: `334ms …👨‍👩‍👧‍👦'\|None` |
| zoo:textField | `வணக்கம்` | 18 and 18 | `4ms 'Hi so long வணக்கம'\|'்'`; `314ms 'Hi so long வணக்கம்'\|None` |
| safari:textarea | `👋` | 13 and 13 | `6ms` stale; `12ms 'Hi so long '\|'👋'`; `313ms` stale; `321ms 'Hi so long 👋'\|None` |
| safari:textarea | family emoji | 22 and 22 | `24ms 'Hi so long '\|'👨‍👩‍👧‍👦'`; `327ms 'Hi so long 👨‍👩‍👧‍👦'\|None` |
| safari:textarea | `வணக்கம்` | 18 and 18 | `22ms 'Hi so long வணக்க'\|'ம்'`; `344ms 'Hi so long வணக்கம்'\|None` |

The caret came back exactly in all nine. Safari moves -1 by one grapheme
cluster. Native fields move -1 by one Unicode scalar inside Tamil (`ம்` is
two scalars; the push shows the caret between them). After an emoji, native
fields sent no push for the -1, only for the +1; the caret positions in
between were not sampled, so whether the -1 moved is not measured.

## 6. Is the nudge visible

Screen recorded with `xcrun simctl io recordVideo` (it writes a frame each
time the screen changes, up to 60 a second) while the nudge ran after a
swap that left `Hi XYZ`; the caret found per frame as the bluest column in
the field.

| Host | Frames with the caret one character back | Time | Frames at the end |
| --- | --- | --- | --- |
| zoo:textView | 19 (column 148 against 182) | 1.968 s to about 2.29 s, about 320 ms | 22 then the blink |
| Messages compose | 17 (column 140 against 174) | about 300 ms | 23 |

The caret is visibly one character back for the whole wait between -1 and
+1. Here that wait is 300 ms, set by the probe; a nudge that sends +1 as
soon as the -1's push arrives (10 to 30 ms, question 4) would show it for
about one or two frames. That shorter case is not measured.

## Not measured

- Reminders, Contacts notes, Calendar notes (question 2 and 3).
- Messages search and compose in dark appearance; focusing Messages compose
  again without relaunch.
- Where the caret is between -1 and +1 after an emoji in native fields.
- The nudge's visibility with +1 sent on the push instead of after 300 ms.

## Process note

The first keyboard build of this round ran before the Mac mini queue gave
this round its turn (the queue had two release jobs running); later builds
and all Simulator work ran inside the turn.
