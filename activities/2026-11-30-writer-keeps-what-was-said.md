# The writer keeps what was said; the whole Dictionary reaches it

**When:** 2026-11-30 night (IST).

**Why:** cyron reported that rewrites were too aggressive and that the Dictionary seemed ignored. His History for 30 Nov (read off his Mac read-only, kept out of the repo) showed 8 of 111 Mac dictations with the meaning changed, all in Amp, 5 of them while he edited a numbered question list by voice: "reword question N into …" came out as only the new wording, "remove question N" was dropped or replaced by that question's text from the screen. 11 of 111 had a Dictionary term wrong. Only the first 100 of his 133 terms reached the writer (the 33 oldest auto-learned words never did), and no auto-learned "heard as" wording was ever sent.

**What changed:**
- `PromptV1`: how much to change now depends on what the text is for. Text composed for people (an email, a post, a ramble) keeps the full polish. Requests to an AI or coding agent, chat replies, notes and remarks about visible text get a light edit: fillers, restarts, corrections and grammar are fixed, and the speaker's sentences and wording are kept. Lists, paragraphs and email layout follow the layout rules for both.
- Instructions about text the speaker can see ("delete item 3", "item 4 should say …") are written as spoken, never carried out.
- Screen text and the field's text are never the text being written. Nothing is copied from them, and no screen surname is added.
- The field decides only how the new text joins it, never which words it has. A spoken name is never turned into "he". A restart of the words the field ends with is written once.
- When the speech model runs two Dictionary names together into one word, the writer writes both names. The light-edit rule had made it keep only one: a joined first name and surname lost the first name in 5 of 6 runs.
- Second review (Fable 5.2, 84): the restart exception now applies only when the field stops mid-sentence. After a finished sentence it had dropped a new sentence's first word when that word repeated the field's last one. The speaker's own corrections ("scratch that", "on second thought") apply with text in the field too; the field rule had kept them word for word. Two examples in the line-break rule (a line ending in a colon, an address) bring back the line break that the rule changes had lost in two linebreak cases. New cases: C11, C12, R13, R14; R12 must keep "we should probably". fidelity.py matches whole words at both ends and flags a list marker the speaker didn't say.
- `DictionaryStore`: every term up to 400 (`PromptV1.dictionaryLimit`) goes to the writer.
- `eval/dictation/fidelity.py` and `fidelity_cases.json`: synthetic look-alikes, scored per set: rewrite, keep, heldout, continuation, dictionary and control.

**Tried and dropped:** sending each auto-learned word's "heard as" wording as a hint. It took the dictionary set to 100. But in the Fable review's probes it changed real names and ordinary words that sounded like a hint: "Karen from HR" became Karan, "Kevin Pillay" became Pillai, and "Brenda Collins" became Brindha. That happened in 12 of 39 control calls, and 20% of the controls still flipped after a stricter rule. Several of the owner's own learned pairs are ordinary words heard as a term. Hints need a filter first, such as pairs learned more than once or confirmed by the user.

**Measured:** GPT-6 Luna, 4 rounds each, checks score. Main is `--cap 100` with main's promptdump. The PR description has the full table and the judged scores.

**Keyterms:** re-tested on STT-3.7 Realtime with this writer. D1 fell to 78.9 because control names flipped, so keyterms stay off.
