# December 31, 2026: optional Writer cleanup for dictation

The old local speech controls disappeared in #472. Their device-local
`cleanupSource` choice now applies to cloud and TinyASR dictation alike.
`none` and the retired `onDevice` writer stay off. Unset and `gemini`
use the selected provider's usual behavior. Turning cleanup back on restores
the saved Gemini mode and Tidy style without changing either preference.

Off uses the existing As spoken path with Dictionary spelling and no Writer
warm-up or prompt. Gemini requests verbatim speech instead of Smart edits.
The iOS app handles keyboard audio through the same service. Fix typed text,
meeting notes and chat retain their own behavior. See [Privacy](../docs/PRIVACY.md).

The regression checks for an attempted Writer lookup, changed words and
spurious warnings on synthetic Standard, Live and TinyASR results. The
default-on and typed-text controls still require a Writer. Reverting the
change restores the previous behavior of ignoring the stored preference.

On the Mac mini, the old service failed all 12 Off cases: each requested
a Writer, changed the transcript and returned a warning. The patched service
passed all 64 selected tests (49 cloud dictation, 14 Neutral voice, one
settings host). Seven multilingual or fixture cases were excluded. The
isolated Mac settings host saved on → off → on, hid the Gemini mode while
off and disabled Tidy style. No installed app, paid calls or device keyboard
were exercised in this check.

Neon scored the first implementation 92/100. Its three Low findings led
to a single Dictionary-corrected draft when there is no Writer, a muted
switch footer and a Custom rules note that follows the effective Gemini
mode on both platforms. A field that cannot swap a draft now keeps the
same spelling as History. The trial merge with #506 retained its handling
of distinct Dictionary forms.

The draft regression reproduced “Stacy” instead of “Stacey” in the draft
alone before the fix. The revised run passed all 65 selected tests, including
the new draft assertion. The Mac host repeated the switch round trip and
showed both footer states in the surrounding text style.

The second review (84/100, one Medium) caught an unnecessary 300 ms
draft wait and a swap of identical text. When cleanup is off or the key
is missing, `write` returns the Dictionary-corrected result for direct
insertion. Writer-backed drafts still appear while the request runs.
Gemini Smart with cleanup on bypasses `write` and keeps its existing
preview. The no-draft assertion failed before the
change and passed after it, along with all 64 focused tests selected for
this run (one additional non-English fixture excluded).

Review usage: 162,007 input, 49,611 output (45,952 thinking), 1,538,473
cache read, 211,618 total. Weekly remaining 35.395586% to 34.178135%;
five-hour remaining 74.93346% to 70.063645%.
Second review: 177,955 input, 39,947 output (34,740 thinking), 2,440,601
cache read, 217,902 total. Weekly remaining 33.409932% to 32.160655%;
five-hour remaining 66.99086% to 61.993736%.

Final review: 97/100, all findings closed. 66,451 input, 10,013 output
(9,399 thinking), 52,418 cache read, 76,464 total. Weekly remaining
32.160655% to 31.862813%; five-hour remaining 61.993736% to 60.802376%.
