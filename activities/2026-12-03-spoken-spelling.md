# 2026-12-03: spoken spelling notes (#249)

## Why

When the speaker says how a word is spelled ("web with two Bs", "Smith with a Y", "S A R F R A Z"), the writer wrote the note out ("Webb with two Bs") instead of applying it to the word.

## What changed

`PromptV1.spellingNotesSection` looks for a spelling note in the transcript: letters said one by one, "with / without a / the / two <letter>", or ", two <letter>s" after a word. "Spell your name with a Y" doesn't count. Only when it finds one does the prompt get a short SPELLING NOTES section that quotes the note and asks for the word as spelled, without the note. Every other dictation gets the same prompt as before, byte for byte: 83 of 83 non-spelling fidelity cases, checked with promptdump against main.

## Why not a standing rule

A rule in the fixed prompt, next to the one for letters spelled out, was tried first, in three wordings (fidelity, 10 rounds unless noted):

| Wording | spelling | heldout | linebreak |
| --- | --- | --- | --- |
| main | 62.0 | 98.2 / 96.4 (two runs) | 99.3 |
| "write the word spelled as described" | 95.0 | 86.4 | 99.3 |
| same, plus "any other instruction about text is written as spoken" | 84.0 | 91.8 | 98.6 |
| short, letters only (4 rounds) | 90.0 | 90.9 | |

Each one made the writer carry out edits the speaker only described ("Number 5 should say …" became the new text; "Change the twelfth to the fourteenth" became "the fourteenth"). Saying it only when a note is there avoids that.

## Measured

- Spelling set (10 synthetic cases, 5 with screen text, 10 rounds): 99.0 (main 62.0). The one miss wrote "Aaron (A A)".
- Controls ("a room with two beds", "plan B", "the A team", "with a capital letter", "spell your name with a Y"): 100.
- The detector fires on no other eval case (fidelity, echo, sentence, linebreak, audio cases) and on none of the owner's 121 transcripts from 29 Nov–2 Dec (checked privately, not copied here). So the other gates can't change.
