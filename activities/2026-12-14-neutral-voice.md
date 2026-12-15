# Neutral voice, 2026-12-14

Hex’s Neutral voice inspired this option. VoiceiQ uses its existing writer and checks content locally. The option adds no model call. The tests compare the disabled prompt byte for byte and use synthetic answers for names, negation, translation and numbers.

Before rebase, the writer test failed nine assertions against the previous service and passed on `5a3ae53a`. The Core suite passed on rerun after a temporary audio file cleanup failed. Both builds passed. Signed, notarized build 103 started with Neutral voice off and saved the enabled setting in test mode.

The rebase keeps main’s spelling and replacement checks on the field-free retry. The content check also compares currencies and number separators. No paid writer evaluation was authorized. Needs a check (for cyron): three real dictations with Neutral voice on.

On December 15, review identified two valid edits that triggered fallback. The writer now checks English digits against `SpokenNumbers` and gives Roman transliteration priority over Neutral voice when the transcript contains non-Latin letters. Synthetic cases cover 42 versus 24 and Tamil in Roman letters.

The next review found that a corrected weekday could revert to the retracted day. Neutral voice now uses the same English day and number repairs for comparison and fallback. It accepts “I mean” without a trailing comma when the replacement ends the sentence. Ordinary cleanup retains its punctuation rules.
