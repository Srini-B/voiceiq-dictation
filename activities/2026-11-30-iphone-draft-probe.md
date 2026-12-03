# 2026-11-30: What the iPhone keyboard can know about a host field

## Why

The keyboard's draft swap (`KeyboardDraft`) types a dictation's transcript as
marked text and later replaces it with one `insertText` of the written text.
Where a host makes the marked text plain without telling the keyboard, that
insert lands beside the draft and the dictation shows twice, so drafts are on
only in four apps (`Delivery.draftHosts`). This run measured what a keyboard
can read about the field, public and private, to find a reading that tells
"the host still holds the draft as marked text" from "the host made it
plain". Measurement only: the shipped swap is unchanged.

## Setup

iOS 27.0 Simulator (24A434), iPhone 17 Pro, a new device with no Apple ID,
deleted afterwards. Debug Simulator build of the VoiceIQiOS scheme with the
probe (`iOS/Keyboard/Sources/DraftProbe.swift`, compiled only under
`DEBUG && targetEnvironment(simulator)`), the field zoo and the page from
`scripts/draft-probe/` (README there has the commands). The keyboard was
enabled and Full Access granted without the Settings UI, by `defaults write`
of `AppleKeyboards` (global domain), `KeyboardsCurrentAndNext`,
`KeyboardLastUsed` and `KeyboardLastUsedForLanguage`, a
`kTCCServiceKeyboardNetwork` row in the device's `TCC.db`, and a reboot
(`probe.py setup`). Taps: `axe touch --down --up`; `axe tap` and `axe type`
did not reach the device.

Ground truth: zoo fields log their own `text`, `markedTextRange` and
`selectedTextRange` every 20 ms; page fields log their value and selection
and their composition events (marked = between `compositionstart` and
`compositionend`). `WKContentView.markedTextRange`, read in the zoo, was nil
in every web sample, so it is not a usable ground truth.

Private state: the proxy is `_UITextDocumentInterface` (subclass of
`UIInputViewControllerInterface`). It holds `_controllerState`
(`_UIInputViewControllerState`) whose `documentState` is a `TIDocumentState`
with `contextBeforeInput`, `markedText`, `selectedText`, `contextAfterInput`,
`selectedRangeInMarkedText`; the proxy also answers `markedText` and
`_documentState`. The probe read `markedText` and `_documentState` in every
sample and callback, and hooked `_handleInputViewControllerState:` (the only
way the host sends state; it arrives on the XPC queue) to log every state the
host pushed. The host's protocol `_UIIVCResponseDelegate` has one method,
`_performInputViewControllerOutput:`: a keyboard has no call that asks the
host for its state. `_UIInputViewControllerOutput` has a
`requiresInputManagerSync` flag, tried in E.

## B: is there a reading that tells marked from host-made-plain?

No. In the fields where the host ended the composition on its own (a page
textarea whose `input` handler sets its own value, and an input that
upper-cases its value, in Safari and in a `WKWebView`), every public reading
and every private one (`markedText`, `_documentState`) stayed exactly as in
a field that kept the draft marked: `before='Hi '`, `markedText=abc`,
`TIDocumentState "Hi {abc|}"`, and no `textWillChange`, `textDidChange`,
`selectionWillChange`, `selectionDidChange` or host push arrived. Forcing a
push (E) made the host send `Hi {abc|}` there too: WebKit reports the draft
as marked even while its page holds `HI ABC` or will put the next insert
beside it. The proxy's state is the keyboard process's own copy, edited call
by call; the host sends state only when a field connects, after the keyboard
moves the cursor, after `requiresInputManagerSync`, and when it refuses a
write (the `refusing` zoo field pushed `Hi {abc|}` back after
`insertText("XYZ")` and the copy reverted).

## A and C: `setMarkedText("abc")` alone, then `insertText("XYZ")`

Sampled at 0, 100, 500 and 1500 ms; the 0 ms sample is taken in the same
turn, before the host applied the call (the field still `'Hi '` everywhere).
`keyboardType` 0, `returnKeyType` 0, `isSecureTextEntry` false,
`textContentType` nil and `hasText` true in every sample of every field;
`documentIdentifier` constant within each run. "composing" = the page saw
`compositionstart` and no `compositionend`.

| Field | Start | abc in field at 100 / 500 / 1500 ms | proxy at 1500 ms: before, after, markedText (private) | callbacks or pushes during A | C: insertText("XYZ") |
|---|---|---|---|---|---|
| safari:contenteditable | end | 'Hiabc' composing / 'Hiabc' composing / 'Hiabc' composing | before='Hi' after=None markedText=abc | none | FAIL: 'HiXYZ' marked=None sel=[5, 0] |
| safari:contenteditable | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| safari:controlled | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before='Hi ' after=None markedText=abc | none | FAIL: 'Hi XYZabc' marked=composing sel=[6, 0] |
| safari:controlled | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi ' after='there' markedText=abc | none | FAIL: 'Hi XYZabcthere' marked=composing sel=[6, 0] |
| safari:input | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| safari:input | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| safari:quill | both | not measured: VoiceiQ keyboard never appeared in the field | \| \| |
| safari:textarea | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| safari:textarea | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| safari:uppercase | end | 'HI ABC' composing / 'HI ABC' composing / 'HI ABC' composing | before='Hi ' after=None markedText=abc | none | FAIL: 'HI XYZABC' marked=composing sel=[6, 0] |
| safari:uppercase | middle | 'HI ABCTHERE' composing / 'HI ABCTHERE' composing / 'HI ABCTHERE' composing | before='Hi ' after='there' markedText=abc | none | FAIL: 'HI XYZABCTHERE' marked=composing sel=[6, 0] |
| zoo:controlled | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:controlled | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:reformatting | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:reformatting | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:refusing | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | FAIL: 'Hi ' marked=None sel=[3, 0] |
| zoo:refusing | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | FAIL: 'Hi therethere' marked=[3, 5] sel=[3, 0] |
| zoo:search | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:search | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:secure | both | not measured: VoiceiQ keyboard never appeared in the field | \| \| |
| zoo:swiftUITextEditor | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:swiftUITextEditor | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:swiftUITextField | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:swiftUITextField | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:textField | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:textField | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zoo:textView | end | 'Hi abc' [3, 3] / 'Hi abc' [3, 3] / 'Hi abc' [3, 3] | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zoo:textView | middle | 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] / 'Hi abcthere' [3, 3] | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zooweb:contenteditable | end | 'Hiabc' composing / 'Hiabc' composing / 'Hiabc' composing | before='Hi' after=None markedText=abc | none | FAIL: 'HiXYZ' marked=None sel=[5, 0] |
| zooweb:contenteditable | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi there' after=None markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zooweb:controlled | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before='Hi ' after=None markedText=abc | none | FAIL: 'Hi XYZabc' marked=composing sel=[6, 0] |
| zooweb:controlled | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi there' after=None markedText=abc | none | FAIL: 'Hi XYZabcthere' marked=composing sel=[6, 0] |
| zooweb:input | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before=None after='Hi ' markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zooweb:input | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before=None after='Hi there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zooweb:quill | both | not measured: VoiceiQ keyboard never appeared in the field | \| \| |
| zooweb:textarea | end | 'Hi abc' composing / 'Hi abc' composing / 'Hi abc' composing | before='Hi ' after=None markedText=abc | none | pass: 'Hi XYZ' marked=None sel=[6, 0] |
| zooweb:textarea | middle | 'Hi abcthere' composing / 'Hi abcthere' composing / 'Hi abcthere' composing | before='Hi ' after='there' markedText=abc | none | pass: 'Hi XYZthere' marked=None sel=[6, 0] |
| zooweb:uppercase | end | 'HI ABC' composing / 'HI ABC' composing / 'HI ABC' composing | before=None after='Hi ' markedText=abc | none | FAIL: 'HI XYZABC' marked=composing sel=[6, 0] |
| zooweb:uppercase | middle | 'HI ABCTHERE' composing / 'HI ABCTHERE' composing / 'HI ABCTHERE' composing | before=None after='Hi there' markedText=abc | none | FAIL: 'HI XYZABCTHERE' marked=composing sel=[6, 0] |

## D: the field changes while `abc` is marked

`abc` marked at `Hi |`, the action sent about 0.8 s later, samples every
250 ms to 3.6 to 4.9 s. Taps reached the device 2.5 to 3.5 s after they were
sent.

| Field | Action | Field afterwards (ground truth) | Proxy readings (`before`, `markedText`, `_documentState`) | Callbacks or host pushes |
|---|---|---|---|---|
| zoo:textField | tap at the text's start | at 4393 ms: `'Hi abc'` marked [3, 3], selection moved from [6, 0] to [3, 0] (the start of the marked text); `abc` still marked | unchanged: `'Hi '`, `abc`, `Hi {abc\|}` | none |
| zoo:textView | tap at the text's start | no change by 4965 ms (the tap did not land in time) | unchanged | none |
| zooweb:controlled | tap at the text's start | no change by 3634 ms | unchanged | none |
| safari:controlled | tap at the text's start | no change by 3634 ms | unchanged | none |
| all four | hardware key `Q` (`axe type`) | no change: `axe type` reported success and typed nothing | unchanged | none |
| zooweb:controlled | the page script sets `value = value` | value unchanged, no `compositionend` (page logged `scriptRewrite`) | unchanged | none |
| safari:controlled | the page script sets `value = value` | value unchanged, no `compositionend` (page logged `scriptRewrite`) | unchanged | none |

An earlier run in this session saw the same in zoo:textField: the tap moved
the selection to [3, 0] at 3707 ms, `abc` stayed marked, and nothing reached
the keyboard. In the D runs the page's own rewrite left the composition
running; it is the input event of the keyboard's own write that ends it (A and
G rows for `controlled` and `uppercase`).

## E: making the host send fresh state

| Field | Trial | host pushed (TIDocumentState text) | callbacks | field 300 ms later | proxy markedText after |
|---|---|---|---|---|---|
| safari:contenteditable | adjust 0 | Hi{abc\|} | textWillChange, textDidChange | 'HiHi' composing | abc |
| safari:contenteditable | insert empty | no push | none | 'Hiabc' composing | abc |
| safari:contenteditable | output requiresInputManagerSync | Hi{abc\|} | textWillChange, textDidChange | 'HiHi' composing | abc |
| safari:controlled | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi abc' None | abc |
| safari:controlled | insert empty | no push | none | 'Hi abc' composing | abc |
| safari:controlled | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi abc' None | abc |
| safari:input | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| safari:input | insert empty | no push | none | 'Hi abc' composing | abc |
| safari:input | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| safari:quill | all | not measured | \| \| |
| safari:textarea | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| safari:textarea | insert empty | no push | none | 'Hi abc' composing | abc |
| safari:textarea | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| safari:uppercase | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'HI ABC' composing | abc |
| safari:uppercase | insert empty | no push | none | 'HI ABC' composing | abc |
| safari:uppercase | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'HI ABC' composing | abc |
| zoo:controlled | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:controlled | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:controlled | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:reformatting | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:reformatting | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:reformatting | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:refusing | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:refusing | insert empty | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:refusing | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:search | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:search | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:search | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:secure | all | not measured | \| \| |
| zoo:swiftUITextEditor | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:swiftUITextEditor | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:swiftUITextEditor | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:swiftUITextField | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:swiftUITextField | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:swiftUITextField | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:textField | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:textField | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:textField | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:textView | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zoo:textView | insert empty | no push | none | 'Hi abc' [3, 3] | abc |
| zoo:textView | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zooweb:contenteditable | adjust 0 | Hi{abc\|} | textWillChange, textDidChange | 'HiHi' composing | abc |
| zooweb:contenteditable | insert empty | no push | none | 'Hiabc' composing | abc |
| zooweb:contenteditable | output requiresInputManagerSync | Hi{abc\|} | textWillChange, textDidChange | 'HiHi' composing | abc |
| zooweb:controlled | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi abc' None | abc |
| zooweb:controlled | insert empty | no push | none | 'Hi abc' composing | abc |
| zooweb:controlled | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi abc' None | abc |
| zooweb:input | adjust 0 | {abc\|}Hi  | textWillChange, textDidChange | 'Hi Hi' composing | abc |
| zooweb:input | insert empty | no push | none | 'Hi abc' composing | abc |
| zooweb:input | output requiresInputManagerSync | {abc\|}Hi  | textWillChange, textDidChange | 'Hi Hi' composing | abc |
| zooweb:quill | all | not measured | \| \| |
| zooweb:textarea | adjust 0 | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zooweb:textarea | insert empty | no push | none | 'Hi abc' composing | abc |
| zooweb:textarea | output requiresInputManagerSync | Hi {abc\|} | textWillChange, textDidChange | 'Hi ' None | abc |
| zooweb:uppercase | adjust 0 | {abc\|}Hi  | textWillChange, textDidChange | 'HI HIABC' composing | abc |
| zooweb:uppercase | insert empty | no push | none | 'HI ABC' composing | abc |
| zooweb:uppercase | output requiresInputManagerSync | {abc\|}Hi  | textWillChange, textDidChange | 'HI HIABC' composing | abc |

`insertText("")` sent nothing and changed nothing. `adjustTextPosition(0)`
and `requiresInputManagerSync` each made the host push its state within
about 10 ms, with `textWillChange` and `textDidChange`. The push left every
reading as it was (`before`, `markedText` and `_documentState` unchanged),
and the pushed state named `abc` as marked in every field, including those
where the next insert lands beside it. Within 300 ms each push also changed
the field: native fields and the plain textarea dropped `abc` (`'Hi '`), the
script-rewritten textarea kept it as plain text (`'Hi abc'`), and the
contenteditable, input and upper-casing fields showed a doubled start text
(`'HiHi'`, `'Hi Hi'`, `'HI HIABC'`) with the composition still open. The
keyboard process made no write in that time. Neither call is a safe probe.

## F: replacing a draft that is already plain

`setMarkedText(text)`, then `unmarkText` alone in a turn, then N ×
`deleteBackward` and `insertText("W")` in one turn, or the Deletes in one
turn and the insert in the next. Expected `Hi W`.

| Field | Text | Deletes | Turns | Result | Field after | Proxy after (before=) |
|---|---|---|---|---|---|---|
| safari:controlled | abc | 3 Deletes (grapheme) | one turn | FAIL | 'Wabc' | 'Hi W' |
| safari:controlled | abc | 3 Deletes (grapheme) | two turns | FAIL | 'Wabc' | 'Hi W' |
| safari:controlled | 300 chars | 300 Deletes (grapheme) | one turn | FAIL | 'WThe quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jump' | 'Hi W' |
| safari:controlled | 300 chars | 300 Deletes (grapheme) | two turns | FAIL | 'WThe quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jump' | 'Hi W' |
| safari:controlled | tamil+wave | 7 Deletes (grapheme) | one turn | FAIL | 'Wவணக்கம் 👋' | 'Hi வணW' |
| safari:controlled | tamil+wave | 7 Deletes (grapheme) | two turns | FAIL | 'Wவணக்கம் 👋' | 'Hi வணW' |
| safari:controlled | tamil+wave | 9 Deletes (codepoint) | one turn | FAIL | 'Wவணக்கம் 👋' | 'Hi W' |
| safari:controlled | tamil+wave | 9 Deletes (codepoint) | two turns | FAIL | 'Wவணக்கம் 👋' | 'Hi W' |
| safari:controlled | tamil+wave | 10 Deletes (utf16) | one turn | FAIL | 'Wவணக்கம் 👋' | 'HiW' |
| safari:controlled | tamil+wave | 10 Deletes (utf16) | two turns | FAIL | 'Wவணக்கம் 👋' | 'HiW' |
| safari:controlled | family | 1 Deletes (grapheme) | one turn | FAIL | 'HiW👨\u200d👩\u200d👧\u200d👦' | 'Hi W' |
| safari:controlled | family | 1 Deletes (grapheme) | two turns | FAIL | 'HiW👨\u200d👩\u200d👧\u200d👦' | 'Hi W' |
| safari:controlled | family | 7 Deletes (codepoint) | one turn | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | None |
| safari:controlled | family | 7 Deletes (codepoint) | two turns | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | 'W' |
| safari:controlled | family | 11 Deletes (utf16) | one turn | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | None |
| safari:controlled | family | 11 Deletes (utf16) | two turns | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | 'W' |
| zoo:textField | abc | 3 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textField | abc | 3 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textField | 300 chars | 300 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textField | 300 chars | 300 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textField | tamil+wave | 7 Deletes (grapheme) | one turn | FAIL | 'Hi வணW' | 'Hi வணW' |
| zoo:textField | tamil+wave | 7 Deletes (grapheme) | two turns | FAIL | 'Hi வணW' | 'Hi வணW' |
| zoo:textField | tamil+wave | 9 Deletes (codepoint) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textField | tamil+wave | 9 Deletes (codepoint) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textField | tamil+wave | 10 Deletes (utf16) | one turn | FAIL | 'HiW' | 'HiW' |
| zoo:textField | tamil+wave | 10 Deletes (utf16) | two turns | FAIL | 'HiW' | 'HiW' |
| zoo:textField | family | 1 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textField | family | 1 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textField | family | 7 Deletes (codepoint) | one turn | FAIL | 'W' | 'W' |
| zoo:textField | family | 7 Deletes (codepoint) | two turns | FAIL | 'W' | 'W' |
| zoo:textField | family | 11 Deletes (utf16) | one turn | FAIL | 'W' | 'W' |
| zoo:textField | family | 11 Deletes (utf16) | two turns | FAIL | 'W' | 'W' |
| zoo:textView | abc | 3 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textView | abc | 3 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textView | 300 chars | 300 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textView | 300 chars | 300 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textView | tamil+wave | 7 Deletes (grapheme) | one turn | FAIL | 'Hi வணW' | 'Hi வணW' |
| zoo:textView | tamil+wave | 7 Deletes (grapheme) | two turns | FAIL | 'Hi வணW' | 'Hi வணW' |
| zoo:textView | tamil+wave | 9 Deletes (codepoint) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textView | tamil+wave | 9 Deletes (codepoint) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textView | tamil+wave | 10 Deletes (utf16) | one turn | FAIL | 'HiW' | 'HiW' |
| zoo:textView | tamil+wave | 10 Deletes (utf16) | two turns | FAIL | 'HiW' | 'HiW' |
| zoo:textView | family | 1 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zoo:textView | family | 1 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zoo:textView | family | 7 Deletes (codepoint) | one turn | FAIL | 'W' | 'W' |
| zoo:textView | family | 7 Deletes (codepoint) | two turns | FAIL | 'W' | 'W' |
| zoo:textView | family | 11 Deletes (utf16) | one turn | FAIL | 'W' | 'W' |
| zoo:textView | family | 11 Deletes (utf16) | two turns | FAIL | 'W' | 'W' |
| zooweb:controlled | abc | 3 Deletes (grapheme) | one turn | FAIL | 'Wabc' | 'Hi W' |
| zooweb:controlled | abc | 3 Deletes (grapheme) | two turns | FAIL | 'Wabc' | 'Hi W' |
| zooweb:controlled | 300 chars | 300 Deletes (grapheme) | one turn | FAIL | 'WThe quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jump' | 'Hi W' |
| zooweb:controlled | 300 chars | 300 Deletes (grapheme) | two turns | FAIL | 'WThe quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jump' | 'Hi W' |
| zooweb:controlled | tamil+wave | 7 Deletes (grapheme) | one turn | FAIL | 'Wவணக்கம் 👋' | 'Hi வணW' |
| zooweb:controlled | tamil+wave | 7 Deletes (grapheme) | two turns | FAIL | 'Wவணக்கம் 👋' | 'Hi வணW' |
| zooweb:controlled | tamil+wave | 9 Deletes (codepoint) | one turn | FAIL | 'Wவணக்கம் 👋' | 'Hi W' |
| zooweb:controlled | tamil+wave | 9 Deletes (codepoint) | two turns | FAIL | 'Wவணக்கம் 👋' | 'Hi W' |
| zooweb:controlled | tamil+wave | 10 Deletes (utf16) | one turn | FAIL | 'Wவணக்கம் 👋' | 'HiW' |
| zooweb:controlled | tamil+wave | 10 Deletes (utf16) | two turns | FAIL | 'Wவணக்கம் 👋' | 'HiW' |
| zooweb:controlled | family | 1 Deletes (grapheme) | one turn | FAIL | 'HiW👨\u200d👩\u200d👧\u200d👦' | 'Hi W' |
| zooweb:controlled | family | 1 Deletes (grapheme) | two turns | FAIL | 'HiW👨\u200d👩\u200d👧\u200d👦' | 'Hi W' |
| zooweb:controlled | family | 7 Deletes (codepoint) | one turn | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | None |
| zooweb:controlled | family | 7 Deletes (codepoint) | two turns | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | 'W' |
| zooweb:controlled | family | 11 Deletes (utf16) | one turn | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | None |
| zooweb:controlled | family | 11 Deletes (utf16) | two turns | FAIL | 'W👨\u200d👩\u200d👧\u200d👦' | 'W' |
| zooweb:textarea | abc | 3 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | abc | 3 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | 300 chars | 300 Deletes (grapheme) | one turn | FAIL | 'Hi The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over the lazy dog while the band plays on. The quick brown fox jumps over t' | 'Hi W' |
| zooweb:textarea | 300 chars | 300 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | tamil+wave | 7 Deletes (grapheme) | one turn | FAIL | 'Hi வணW' | 'Hi வணW' |
| zooweb:textarea | tamil+wave | 7 Deletes (grapheme) | two turns | FAIL | 'Hi வணW' | 'Hi வணW' |
| zooweb:textarea | tamil+wave | 9 Deletes (codepoint) | one turn | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | tamil+wave | 9 Deletes (codepoint) | two turns | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | tamil+wave | 10 Deletes (utf16) | one turn | FAIL | 'HiW' | 'HiW' |
| zooweb:textarea | tamil+wave | 10 Deletes (utf16) | two turns | FAIL | 'HiW' | 'HiW' |
| zooweb:textarea | family | 1 Deletes (grapheme) | one turn | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | family | 1 Deletes (grapheme) | two turns | pass | 'Hi W' | 'Hi W' |
| zooweb:textarea | family | 7 Deletes (codepoint) | one turn | FAIL | 'W' | None |
| zooweb:textarea | family | 7 Deletes (codepoint) | two turns | FAIL | 'W' | 'W' |
| zooweb:textarea | family | 11 Deletes (utf16) | one turn | FAIL | 'W' | None |
| zooweb:textarea | family | 11 Deletes (utf16) | two turns | FAIL | 'W' | 'W' |

Native fields and the plain web textarea delete one Unicode scalar per
Delete, except that an emoji, the family's ZWJ sequence included, goes in
one: `வணக்கம் 👋` needs 9 Deletes (its code points; a virama goes alone, 👋
takes one), the family needs 1. Swift's grapheme count (7) leaves `வண`, and
the UTF-16 count (10) also takes the space before it. The proxy's copy
counted the same way and agreed with the field. One turn or two made no
difference, except zooweb:textarea's 300 Deletes in one turn, where the page
still held 244 characters 600 ms later; over two turns it was exact. In the
script-rewritten fields the page's handler put the caret back before the
draft when `unmarkText` ended the composition, so the Deletes took `Hi `
and `W` went first, while the proxy read `Hi W`.

## G: dictations through the keyboard's draft code

The probe played the app (draft, then written text 1 s later) and drafts went
into every host (`DraftProbe.draftsEverywhere`). "pass" means the field's
words match the expected words, ignoring case and spacing (the keyboard fits
case and spaces to the text around the cursor); "spacing only" means the
same characters with spaces missing or doubled (web fields with the cursor in
the middle, see "Different between runs"); the actual text is quoted exactly,
long ones shortened with "…". Both script-rewritten page fields left the raw
transcript beside the written text in every scenario; every native field
except `refusing` (which takes no text) and one `reformatting` run kept the
text exact; the plain page fields and Safari kept it exact.

| Field | Start | Scenario | Result | Actual text | Notes |
|---|---|---|---|---|---|
| safari:contenteditable | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| safari:contenteditable | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| safari:contenteditable | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| safari:contenteditable | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| safari:contenteditable | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| safari:contenteditable | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| safari:contenteditable | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| safari:contenteditable | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. \xa0Noted and again. there' |  |
| safari:contenteditable | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| safari:contenteditable | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| safari:contenteditable | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| safari:contenteditable | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| safari:controlled | end | earlier text, dictation | FAIL | 'Hi so this is what I wrote.so this is what i said' | raw transcript left in |
| safari:controlled | end | dictation, Noted, dictation | FAIL | 'Hi so this is what I wrote. Noted and again. and againso this is what i said' | raw transcript left in |
| safari:controlled | end | two back to back | FAIL | 'Hi so this is what I wrote. And again.so this is what I wro…inso this is what i said' | raw transcript left in; 'so this is what I wrote.' twice |
| safari:controlled | end | key and Delete while marked | FAIL | 'Hi so this is what i saidso this is what i said' | 'so this is what i said' twice |
| safari:controlled | end | 300-character draft | FAIL | 'Hi we should move the launch to Thursday, because the build… the team needs two more' |  |
| safari:controlled | end | Tamil with an emoji | FAIL | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க' |  |
| safari:controlled | middle | earlier text, dictation | FAIL | 'Hi so this is what I wrote. so this is what i said there' | raw transcript left in |
| safari:controlled | middle | dictation, Noted, dictation | FAIL | 'Hi so this is what I wrote.  Noted and again.  and again so this is what i said there' | raw transcript left in |
| safari:controlled | middle | two back to back | FAIL | 'Hi so this is what I wrote. And again. so this is what I wr…his is what i said there' | raw transcript left in; 'so this is what I wrote.' twice |
| safari:controlled | middle | key and Delete while marked | FAIL | 'Hi so this is what i said so this is what i said there' | 'so this is what i said' twice |
| safari:controlled | middle | 300-character draft | FAIL | 'Hi we should move the launch to Thursday, because the build…eam needs two more there' |  |
| safari:controlled | middle | Tamil with an emoji | FAIL | 'Hi வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க there' | 'வணக்கம் நண்பரே 👋 எப்படி ' missing |
| safari:input | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| safari:input | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| safari:input | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| safari:input | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| safari:input | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| safari:input | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| safari:input | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| safari:input | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| safari:input | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| safari:input | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| safari:input | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| safari:input | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| safari:textarea | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| safari:textarea | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| safari:textarea | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| safari:textarea | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| safari:textarea | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| safari:textarea | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| safari:textarea | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| safari:textarea | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| safari:textarea | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| safari:textarea | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| safari:textarea | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| safari:textarea | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| safari:uppercase | end | earlier text, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE.SO THIS IS WHAT I SAID' |  |
| safari:uppercase | end | dictation, Noted, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE. NOTED AND AGAIN. AND AGAINSO THIS IS WHAT I SAID' |  |
| safari:uppercase | end | two back to back | FAIL | 'HI SO THIS IS WHAT I WROTE. AND AGAIN.SO THIS IS WHAT I WRO…INSO THIS IS WHAT I SAID' | 'so this is what I wrote.' twice |
| safari:uppercase | end | key and Delete while marked | FAIL | 'HI SO THIS IS WHAT I SAIDSO THIS IS WHAT I SAID' | 'so this is what i said' twice |
| safari:uppercase | end | 300-character draft | FAIL | 'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY, BECAUSE THE BUILD… THE TEAM NEEDS TWO MORE' |  |
| safari:uppercase | end | Tamil with an emoji | FAIL | 'HI வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க' |  |
| safari:uppercase | middle | earlier text, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE. SO THIS IS WHAT I SAID THERE' |  |
| safari:uppercase | middle | dictation, Noted, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE.  NOTED AND AGAIN.  AND AGAIN SO THIS IS WHAT I SAID THERE' |  |
| safari:uppercase | middle | two back to back | FAIL | 'HI SO THIS IS WHAT I WROTE. AND AGAIN. SO THIS IS WHAT I WR…HIS IS WHAT I SAID THERE' | 'so this is what I wrote.' twice |
| safari:uppercase | middle | key and Delete while marked | FAIL | 'HI SO THIS IS WHAT I SAID SO THIS IS WHAT I SAID THERE' | 'so this is what i said' twice |
| safari:uppercase | middle | 300-character draft | FAIL | 'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY, BECAUSE THE BUILD…EAM NEEDS TWO MORE THERE' |  |
| safari:uppercase | middle | Tamil with an emoji | FAIL | 'HI வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க THERE' |  |
| zoo:controlled | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:controlled | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:controlled | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:controlled | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:controlled | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:controlled | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:controlled | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:controlled | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:controlled | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:controlled | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:controlled | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:controlled | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:reformatting | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:reformatting | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:reformatting | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:reformatting | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:reformatting | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:reformatting | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:reformatting | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:reformatting | middle | dictation, Noted, dictation | FAIL | 'Hi so this is what I wrote. Notedt and again. here' |  |
| zoo:reformatting | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:reformatting | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:reformatting | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:reformatting | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:refusing | end | earlier text, dictation | FAIL | 'Hi ' | 'so this is what I wrote.' missing |
| zoo:refusing | end | dictation, Noted, dictation | FAIL | 'Hi ' | 'so this is what I wrote.' missing; 'Noted' missing; 'and again.' missing |
| zoo:refusing | end | two back to back | FAIL | 'Hi ' | 'so this is what I wrote.' missing; 'and again.' missing |
| zoo:refusing | end | key and Delete while marked | FAIL | 'Hi ' | 'so this is what i said' missing |
| zoo:refusing | end | 300-character draft | FAIL | 'Hi ' | 'We should move the launc' missing |
| zoo:refusing | end | Tamil with an emoji | FAIL | 'Hi ' | 'வணக்கம் நண்பரே 👋 எப்படி ' missing |
| zoo:refusing | middle | earlier text, dictation | FAIL | 'Hi therethere' | 'so this is what I wrote.' missing |
| zoo:refusing | middle | dictation, Noted, dictation | FAIL | 'Hi therethere' | 'so this is what I wrote.' missing; 'Noted' missing; 'and again.' missing |
| zoo:refusing | middle | two back to back | FAIL | 'Hi therethere' | 'so this is what I wrote.' missing; 'and again.' missing |
| zoo:refusing | middle | key and Delete while marked | FAIL | 'Hi therethere' | 'so this is what i said' missing |
| zoo:refusing | middle | 300-character draft | FAIL | 'Hi therethere' | 'We should move the launc' missing |
| zoo:refusing | middle | Tamil with an emoji | FAIL | 'Hi therethere' | 'வணக்கம் நண்பரே 👋 எப்படி ' missing |
| zoo:search | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:search | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:search | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:search | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:search | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:search | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:search | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:search | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:search | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:search | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:search | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:search | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:swiftUITextEditor | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:swiftUITextEditor | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:swiftUITextEditor | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:swiftUITextEditor | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:swiftUITextEditor | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:swiftUITextEditor | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:swiftUITextEditor | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:swiftUITextEditor | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:swiftUITextEditor | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:swiftUITextEditor | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:swiftUITextEditor | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:swiftUITextEditor | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:swiftUITextField | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:swiftUITextField | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:swiftUITextField | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:swiftUITextField | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:swiftUITextField | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:swiftUITextField | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:swiftUITextField | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:swiftUITextField | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:swiftUITextField | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:swiftUITextField | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:swiftUITextField | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:swiftUITextField | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:textField | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:textField | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:textField | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:textField | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:textField | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:textField | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:textField | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:textField | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:textField | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:textField | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:textField | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:textField | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zoo:textView | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zoo:textView | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zoo:textView | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zoo:textView | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zoo:textView | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zoo:textView | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zoo:textView | middle | earlier text, dictation | pass | 'Hi so this is what I wrote. there' |  |
| zoo:textView | middle | dictation, Noted, dictation | pass | 'Hi so this is what I wrote.  Noted and again. there' |  |
| zoo:textView | middle | two back to back | pass | 'Hi so this is what I wrote. And again. there' |  |
| zoo:textView | middle | key and Delete while marked | pass | 'Hi so this is what i said there' |  |
| zoo:textView | middle | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…the team needs two there' |  |
| zoo:textView | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zooweb:contenteditable | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zooweb:contenteditable | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zooweb:contenteditable | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zooweb:contenteditable | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zooweb:contenteditable | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zooweb:contenteditable | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zooweb:contenteditable | middle | earlier text, dictation | spacing only | 'Hi \xa0so this is what I wrote.there' |  |
| zooweb:contenteditable | middle | dictation, Noted, dictation | spacing only | 'Hi \xa0so this is what I wrote. Noted and again.there' |  |
| zooweb:contenteditable | middle | two back to back | spacing only | 'Hi \xa0so this is what I wrote. And again.there' |  |
| zooweb:contenteditable | middle | key and Delete while marked | spacing only | 'Hi \xa0so this is what i saidthere' |  |
| zooweb:contenteditable | middle | 300-character draft | spacing only | 'Hi \xa0we should move the launch to Thursday, because the b… the team needs twothere' |  |
| zooweb:contenteditable | middle | Tamil with an emoji | spacing only | 'Hi \xa0வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?there' |  |
| zooweb:controlled | end | earlier text, dictation | FAIL | 'Hi so this is what I wrote.so this is what i said' | raw transcript left in |
| zooweb:controlled | end | dictation, Noted, dictation | FAIL | 'Hi so this is what I wrote. Noted and again. and againso this is what i said' | raw transcript left in |
| zooweb:controlled | end | two back to back | FAIL | 'Hi so this is what I wrote. And again.so this is what I wro…inso this is what i said' | raw transcript left in; 'so this is what I wrote.' twice |
| zooweb:controlled | end | key and Delete while marked | FAIL | 'Hi so this is what i saidkso this is what i said' | 'so this is what i said' twice |
| zooweb:controlled | end | 300-character draft | FAIL | 'Hi we should move the launch to Thursday, because the build… the team needs two more' |  |
| zooweb:controlled | end | Tamil with an emoji | FAIL | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க' |  |
| zooweb:controlled | middle | earlier text, dictation | FAIL | 'Hi  so this is what I wrote. so this is what i saidthere' | raw transcript left in |
| zooweb:controlled | middle | dictation, Noted, dictation | FAIL | 'Hi  so this is what I wrote. Noted and again. and again so this is what i saidthere' | raw transcript left in |
| zooweb:controlled | middle | two back to back | FAIL | 'Hi  so this is what I wrote. And again. so this is what I w…this is what i saidthere' | raw transcript left in; 'so this is what I wrote.' twice |
| zooweb:controlled | middle | key and Delete while marked | FAIL | 'Hi  so this is what i said so this is what i saidthere' | 'so this is what i said' twice |
| zooweb:controlled | middle | 300-character draft | FAIL | 'Hi  we should move the launch to Thursday, because the buil…team needs two morethere' |  |
| zooweb:controlled | middle | Tamil with an emoji | FAIL | 'Hi  வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? வணக்கம் நண்பா 👋 எப்படி இருக்கீங்கthere' |  |
| zooweb:input | end | earlier text, dictation | pass | 'Hi So this is what I wrote. ' |  |
| zooweb:input | end | dictation, Noted, dictation | pass | 'Hi So this is what I wrote.  Noted and again. ' |  |
| zooweb:input | end | two back to back | pass | 'Hi So this is what I wrote. And again. ' |  |
| zooweb:input | end | key and Delete while marked | pass | 'Hi So this is what i said ' |  |
| zooweb:input | end | 300-character draft | pass | 'Hi We should move the launch to Thursday, because the build… and the team needs two ' |  |
| zooweb:input | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? ' |  |
| zooweb:input | middle | earlier text, dictation | pass | 'Hi So this is what I wrote. there' |  |
| zooweb:input | middle | dictation, Noted, dictation | pass | 'Hi So this is what I wrote.  Noted and again. there' |  |
| zooweb:input | middle | two back to back | pass | 'Hi So this is what I wrote. And again. there' |  |
| zooweb:input | middle | key and Delete while marked | pass | 'Hi So this is what i said there' |  |
| zooweb:input | middle | 300-character draft | pass | 'Hi We should move the launch to Thursday, because the build…the team needs two there' |  |
| zooweb:input | middle | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? there' |  |
| zooweb:textarea | end | earlier text, dictation | pass | 'Hi so this is what I wrote.' |  |
| zooweb:textarea | end | dictation, Noted, dictation | pass | 'Hi so this is what I wrote. Noted and again.' |  |
| zooweb:textarea | end | two back to back | pass | 'Hi so this is what I wrote. And again.' |  |
| zooweb:textarea | end | key and Delete while marked | pass | 'Hi so this is what i said' |  |
| zooweb:textarea | end | 300-character draft | pass | 'Hi we should move the launch to Thursday, because the build…y and the team needs two' |  |
| zooweb:textarea | end | Tamil with an emoji | pass | 'Hi வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?' |  |
| zooweb:textarea | middle | earlier text, dictation | spacing only | 'Hi  so this is what I wrote.there' |  |
| zooweb:textarea | middle | dictation, Noted, dictation | spacing only | 'Hi  so this is what I wrote. Noted and again.there' |  |
| zooweb:textarea | middle | two back to back | spacing only | 'Hi  so this is what I wrote. And again.there' |  |
| zooweb:textarea | middle | key and Delete while marked | spacing only | 'Hi  so this is what i saidthere' |  |
| zooweb:textarea | middle | 300-character draft | spacing only | 'Hi  we should move the launch to Thursday, because the buil… the team needs twothere' |  |
| zooweb:textarea | middle | Tamil with an emoji | spacing only | 'Hi  வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?there' |  |
| zooweb:uppercase | end | earlier text, dictation | FAIL | 'HI SO THIS IS WHAT I SAID ' | 'so this is what I wrote.' missing |
| zooweb:uppercase | end | dictation, Noted, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE.  NOTED AND AGAIN.  AND AGAIN SO THIS IS WHAT I SAID ' |  |
| zooweb:uppercase | end | two back to back | FAIL | 'HI SO THIS IS WHAT I WROTE. AND AGAIN. SO THIS IS WHAT I WR… SO THIS IS WHAT I SAID ' | 'so this is what I wrote.' twice |
| zooweb:uppercase | end | key and Delete while marked | FAIL | 'HI SO THIS IS WHAT I SAID SO THIS IS WHAT I SAID ' | 'so this is what i said' twice |
| zooweb:uppercase | end | 300-character draft | FAIL | 'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY, BECAUSE THE BUILD…THE TEAM NEEDS TWO MORE ' |  |
| zooweb:uppercase | end | Tamil with an emoji | FAIL | 'HI வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க ' |  |
| zooweb:uppercase | middle | earlier text, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE. SO THIS IS WHAT I SAID THERE' |  |
| zooweb:uppercase | middle | dictation, Noted, dictation | FAIL | 'HI SO THIS IS WHAT I WROTE.  NOTED AND AGAIN.  AND AGAIN SO THIS IS WHAT I SAID THERE' |  |
| zooweb:uppercase | middle | two back to back | FAIL | 'HI SO THIS IS WHAT I WROTE. AND AGAIN. SO THIS IS WHAT I WR…HIS IS WHAT I SAID THERE' | 'so this is what I wrote.' twice |
| zooweb:uppercase | middle | key and Delete while marked | FAIL | 'HI SO THIS IS WHAT I SAID SO THIS IS WHAT I SAID THERE' | 'so this is what i said' twice |
| zooweb:uppercase | middle | 300-character draft | FAIL | 'HI WE SHOULD MOVE THE LAUNCH TO THURSDAY, BECAUSE THE BUILD…EAM NEEDS TWO MORE THERE' |  |
| zooweb:uppercase | middle | Tamil with an emoji | FAIL | 'HI வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்? வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க THERE' |  |

## Not measured

- System apps: Messages compose and search, Reminders, Contacts notes,
  Calendar notes, and Settings or Spotlight search were not measured tonight.
  The suite can drive them (`app:<bundle>:<label>...` hosts), but the run
  spent its window on the zoo and page fields, and a system app's ground
  truth is only its accessibility value (no marked range, no history), so A,
  B, D and E there would show proxy readings only. Their G results from
  2026-11-28 (`activities/2026-11-28-iphone-draft-hosts.md`) stand.
- Secure field (`zoo:secure`): iOS shows its own keyboard in a secure field,
  never a third-party one; the VoiceiQ keyboard never appeared.
- Quill, in Safari and in the zoo's `WKWebView`: the tap never gave the
  editor focus with the VoiceiQ keyboard up, so no Quill cell was measured.
- D, hardware keyboard: `axe type` reported success and changed nothing in
  the field, so no hardware-key cell was measured.
- Ground truth of marked text inside `WKWebView`: `WKContentView`'s
  `markedTextRange` was nil in every sample, so web cells use the page's
  composition events instead.
- The 0 ms sample of A is taken in the same run-loop turn as
  `setMarkedText`, before the host could apply it; it shows the proxy's copy
  only.
- Third-party apps: see "Third-party apps" below.

## Third-party apps

Expo Go installs in the Simulator without the App Store: its Simulator build
(Expo Go 58.0.7, `iosClientUrl` from
`https://exp.host/--/api/v2/versions/latest`) installed with
`simctl install`, and it ran `scripts/draft-probe/rn/App.js`, a controlled
React Native `TextInput` (Expo SDK 58, React Native 0.88.1) served by a
local Metro server. Its ground truth is the app's own `onChangeText` log
(`onSelectionChange` logged stale state and is ignored). One run each, by
hand, with the cursor at the end; the field could not be reset between runs
(each reopen asks "Open in Expo Go?").

| Run | What happened |
|---|---|
| A | `setMarkedText("abc")` on `Hi `: no `onChangeText`, selection moved to [6, 0]; proxy `before='Hi '`, `markedText=abc`, `Hi {abc\|}`, no callback or push through 1781 ms |
| C | `insertText("XYZ")`: `onChangeText` `'Hi XYZ'`: pass |
| G, earlier text then a dictation (on `Hi XYZ`) | the draft fired `onChangeText` `'Hi XYZ so this is what i said'` and the app wrote it back as state while marked; the swap's insert then gave `'Hi XYZ so this is what I wrote.'`: pass, nothing doubled |
| E, `adjustTextPosition(0)` | host push `…{abc\|}`, `textWillChange`, `textDidChange`; then `onChangeText` `'Hi XYZ so this is what I wrote.'`: the push dropped `abc`, as in the native fields |

A Chromium Simulator build was not tried: the half hour went to Expo Go.

## Different between runs

- Taps from `axe touch` landed 2.5 to 3.5 s late, and some not at all inside
  a D run's 4 s window (zoo:textView, the web fields); the same tap on
  zoo:textField moved the selection at 3.7 s in one run and 4.4 s in another.
- The first Safari runs tapped the address bar (the page field is not in the
  accessibility tree, and the address bar is a text field); those runs were
  discarded and Safari's textarea and input rerun after the fix.
- Web fields with the cursor in the middle: the page puts the caret at 3 with
  script after the tap, and WebKit did not always tell the keyboard. In some
  runs the proxy read `before='Hi there' after=None` while the caret was at 3
  (zooweb:controlled, zooweb:input, zooweb:uppercase in A), so the keyboard
  fitted spaces for the wrong place; G marks such rows "spacing only" when
  the words match.
