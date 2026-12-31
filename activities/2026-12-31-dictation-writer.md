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
