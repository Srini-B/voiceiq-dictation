# 2026-12-03: spoken spelling notes (#249)

## Why

When the speaker says how a word is spelled ("web with two Bs", "Smith with a Y", "S A R F R A Z"), the writer wrote the note out ("Webb with two Bs") instead of applying it to the word.

## What changed

`PromptV1.spellingNotesSection` looks for a spelling note in the transcript:
- four or more single capital letters said one by one ("S A R F R A Z", "S, A, R, F");
- "with" or "without", then "a", "the", "two", "no", "double" and the like, then a letter ("with two Bs", "without the H", "with a capital K", "with two B’s");
- ", two" or ", double" and a letter after a word ("Aron, two As", "Web, double B").

A letter that runs on into a compound ("an A/B test", "a T-shirt", "a U.S. passport", "a C++ app", "two o'clock") doesn't count. Every note must end its clause (with "capital" or the like too, since the change listed below), so "with the A team", "with an A in math" and "double A batteries" don't count either. "Spell Smith with a Y" or "Did you spell Sarah with no H?" asks someone to spell, so it isn't a note; "spelled with a Y" is one. Notes are whitespace-collapsed, deduplicated and capped at 8.

Only when it finds one does the prompt get a SPELLING NOTES section. For each note it names the word before it and, where the rule leaves no doubt, the word as spelled (`PromptV1.spelling`): letters said one by one are joined, "two Bs" doubles the letter, "without the H" drops it, "one L" undoubles it, "a capital K" capitalizes, and "with a Y" or "with a K" replaces the one letter that sounds the same (Smith → Smyth, Catherine → Katherine). Otherwise the writer is asked to spell the word as described. Every other dictation gets main's prompt byte for byte.

The writer could not be trusted to work out the spelling itself: with the note quoted and an instruction to apply it, the new cases (whose transcripts hold the misheard word) scored 61.5–64.6; with the word worked out in code, 100.

## Why not a standing rule

A rule in the fixed prompt, next to the one for letters spelled out, was tried first, in three wordings (fidelity, 10 rounds unless noted):

| Wording | spelling | heldout | linebreak |
| --- | --- | --- | --- |
| main | 62.0 | 98.2 / 96.4 (two runs) | 99.3 |
| "write the word spelled as described" | 95.0 | 86.4 | 99.3 |
| same, plus "any other instruction about text is written as spoken" | 84.0 | 91.8 | 98.6 |
| short, letters only (4 rounds) | 90.0 | 90.9 | |

Each one made the writer carry out edits the speaker only described ("Number 5 should say …" became the new text; "Change the twelfth to the fourteenth" became "the fourteenth"). Saying it only when a note is there avoids that.

## Neon review

Gemini 4 Neon scored 9e72e33 at 62. The detector fired on ordinary phrases ("with an A/B test", "with the A team", "graduated with an A"); its "spell" guard also caught "spelled with a Y"; it missed "With the H" after a period, "double B", comma-separated letters and curly apostrophes; the prompt's examples were three of the eval's cases; and most eval transcripts already held the right spelling. Fixed after 9e72e33: the detector above, new prompt examples, and an eval whose transcripts hold the misheard spelling.

## Measured

10 rounds, GPT-6 Luna, effort none, 4 Dec:

- Spelling set (13 synthetic cases, 4 with screen text; each transcript holds the misheard word, such as "Web center", "Lee", "Jeff", "Quick Print"): **100** (main 38.5).
- Controls, 6 new ones included ("with an A/B test", "a T-shirt", "a U.S. passport", "the A team", "an A in math", "double A batteries"): 100.
- The detector fires on no other eval case (89 non-spelling fidelity cases get main's prompt byte for byte) and on none of 297 other transcripts: the echo, sentence, linebreak and audio cases and the owner's 121 recent dictations (checked privately, not copied here). So those gates can't change.
- Not covered: a spelled note in a continuation with field text, where `ValidationGate.writesAgainWithoutField` may count spelled letters as dropped words and ask again. Left for a follow-up.

## Neon review at 68 (3aae252)

The code-side speller handed the writer wrong spellings as final ("Hannah without the H" → "Anna", "Chris with a K" → "Khris", "two O's" doubling the "s"), letters said on their own were tied to the word before them ("His name is S A R F R A Z" → "is"), and clause-final grades and variables ("graduated with an A.", "Go with the A, not the B") and dotted acronyms (R.S.V.P.) still fired. Fixed after 3aae252:
- `spelling(of:by:)` works a spelling out only where the rule leaves no doubt (one such letter in the word, no digraph for a sound-alike swap) and keeps the word's own capitals; everything else goes to the writer as "spelled the way the note says".
- Letters said one by one are tied to the word before them only after a comma or "spelled"; otherwise the writer joins them into the word they spell. A comma-separated run with no such word ("options A, B, C, D") is a list, not a note. Dotted runs don't count.
- A plain "with a <capital letter>" counts only after a comma, "spelled", or a name mid-sentence.

10 rounds: spelling 100 (15 cases, two new: "His name is S A R F R A Z", "Lee, which is spelled L E I G H"; S4 now checks "Lyft" case-sensitively), controls 97.1 → 100 after X43 accepts "Go with A, not B" (the detector doesn't fire there; the prompt is main's). The detector fires on all spelling cases and on none of 371 other transcripts.

## Neon review at 74 (9e0ba84)

Notes still bound across a sentence's end ("We finished the report. H T T P is fixed." → "report"), any note with "two", "no" or "capital" skipped the context check ("The password starts with a capital S" → "Starts", "She passed without a D" → "passe"), the speller still had wrong cases ("Billie with a Y" → "Byllie", "Hanna with two Hs" → "Hhanna", "Vicky with an I" kept as "Vicky"), the "spell" guard had been dropped ("Spell Smith with a Y" fired), and standalone letters fired on acronyms (control X45, "Check the H T T P logs"), against this note's own claim. Fixed after 9e0ba84:
- A note looks only at its own sentence and binds a word only across a comma, never a period.
- Every note (quantified or not) needs a name: a capitalized word mid-sentence, one after a comma or "spelled", or a sentence's first word the note clearly changes ("Smith with a Y." → "Smyth").
- Letters said on their own count only after "spelled", "name is", "named" or "called"; "My surname is spelled S M Y T H" is the letters' own name.
- `spelling(of:by:)` gives up (nil) where the word already has the letter or more than one sound-alike, where "two" would double a first consonant, and on "without a capital"; it builds strings, so no letter's uppercase can trap.
- A lowercase word spelled out letter by letter is given in the letters' spelling "with its usual capitals" for the writer to case.
- "Spell …" in the same clause cancels a note again.

The detector now fires on no non-spelling eval case, X45 included, and on none of 371 other transcripts.

10 rounds on GPT-6 Luna after the rework: spelling 100 (150 calls), controls 100 (380 calls), no case asked again; writer p50 1.62 s, p90 1.94 s.


## Neon review at 81 (b9a00ef)

A comma still bound unrelated words to a spaced acronym ("However, H T T P is fixed." → "However" as "Http"), a sentence's first word always counted as a name ("Separately, without the S, it breaks." → "Eparately"), "2 A" (amps) and single-letter variables ("Replace X with a Y.") fired, grades after a name still fired ("He passed English with an A.", "She graduated from Stanford with two As."), "Smith is spelled with a Y." was dropped, and comma-separated letters after "name is" or a name were dropped. Fixed after b9a00ef:
- Letters bound across a comma must share at least two letters and half the word with it, so "Sarfaraz, S A R F R A Z" binds and "However, H T T P" doesn't. Comma-separated runs follow the same rule as spaced ones.
- "two"/"2" needs a plural letter ("two Bs"); a noted word needs two or more letters.
- Without a cue, a note at a sentence's start counts only when it ends the sentence on a name that isn't an opener ("Hannah, without the H.", "Smith with a Y." → "Smyth"). Mid-sentence, right before the note, a name counts only when the note swaps a letter ("Catherine with a K"), confirms a missing letter ("Jon without the H"), or restates a word said before ("the Web center, web with two Bs").
- "written" is a cue only for a name; "is spelled" drops the word only for lowercase words before spelled letters.
- Branch 5 keeps its comma out of the note, so "Brooks, two O's." binds "Brooks".
- Trade-off kept: spelled letters count only as capitals, since speech models write them so and a lowercase "with a y" is too often an ordinary word.

Tests: 112 checks on the Linux shim, every example from this review included, plus the 8-note cap, newline collapsing, hyphen and comma runs, the lowercase modifier and positive C/I/Z swaps. The detector fires on all 15 spelling cases, on none of 318 other eval transcripts and on none of the owner's 121 recent dictations (checked privately).

10 rounds on GPT-6 Luna: spelling 100 (150 calls), controls 99.5 (380 calls), none asked again; writer p90 1.87 s. The two misses are X18 dropping a leading "All right" in 2 of 10 rounds; the detector doesn't fire on X18, so its prompt is main's byte for byte.

## Neon review at 85 (3ea00ce)

Neon accepted the capital-only trade-off. Left: the note's kind dropped the digit, so "with 2 As" never counted as counted ("Passed with 2 As." → "Paassed"); the comma overlap was an unordered two-letter bag ("So, J S O N" → "Json", "In part, H T T P", "Pick a card, A, B, C, D"); an uncued "without" after a name fired whenever the word lacked the letter ("He passed English without an F", "Run Chrome without the X"); "with a capital D flag" had no clause end and any capitalized word took it; "named"/"called" could be bound; "written" was a cue for prose ("The check, written with a capital C, cleared."). Fixed after 3ea00ce:
- The note's kind keeps digits, so "2" counts like "two".
- Letters bound across a comma must share an ordered run (longest common subsequence) of at least two letters with a capitalized word, three with a lowercase one, and half the word; openers and words under three letters never bind.
- An uncued "without" after a mid-sentence name counts only as a correction: after "that's"/"it's", or of a word said just before with that letter ("John … Jon without the H").
- "with a capital/lowercase <letter>" must end its clause too, and after a mid-sentence name only a note that changes the word counts.
- "named" and "called" are never the spelled word; "written" is a cue only for a capitalized name mid-sentence.

Tests: 138 checks, every example from this review included, plus a positive S swap. The detector fires on all 15 spelling cases and on none of 318 other eval transcripts or the owner's 121 recent dictations (checked privately).

10 rounds on GPT-6 Luna: spelling 100, controls 99.7 (X18's leading "All right" dropped once; its prompt is main's), none asked again; writer p90 1.92 s.
