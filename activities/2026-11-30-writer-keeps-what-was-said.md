# The writer keeps what was said; the whole Dictionary reaches it

**When:** 2026-11-30 night (IST).

**Why:** cyron reported that rewrites were too aggressive and that the Dictionary seemed ignored. His History for 30 Nov (read off his Mac read-only, kept out of the repo) showed 8 of 111 Mac dictations with the meaning changed, all in Amp, 5 of them while he edited a numbered question list by voice: "reword question N into …" came out as only the new wording, "remove question N" was dropped or replaced by that question's text from the screen. 11 of 111 had a Dictionary term wrong. Only the first 100 of his 133 terms reached the writer (the 33 oldest auto-learned words never did), and no auto-learned "heard as" wording was ever sent.

**What changed:**
- `PromptV1`: how much to change now depends on what the text is for. Text composed for people (an email, a post, a ramble) keeps the full polish; requests to an AI or coding agent, chat replies, notes and remarks about visible text get a light edit (fillers, restarts, corrections and grammar, the speaker's sentences and wording kept). Instructions about text the speaker can see ("remove question 5", "reword point 3 into …") are written as spoken, never carried out. Screen text and the field's text are never the text being written: nothing is copied from them, no screen surname is added, and the field decides only how CLEAN joins it, never which words it has (a spoken name is never turned into "he").
- `DictionaryStore`: every term up to 400 (`PromptV1.dictionaryLimit`) goes to the writer, and each auto-learned word's `learnedFrom` goes as a `HEARD BEFORE` hint (`heardAs()`). Still never a replacement rule.
- `eval/dictation/fidelity.py` and `fidelity_cases.json`: synthetic look-alikes, scored per side: rewrite (welcome rewrites), keep (words that must stay), continuation, dictionary.

**Measured** (GPT-6 Luna, 3 rounds, checks score; see the PR for the judged score): see the PR description.

**Keyterms:** re-tested; see the PR.
