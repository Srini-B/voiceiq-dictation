# 2026-12-07: Writer leftovers after the clean-verbatim rules

Three follow-ups to #298 (activities/2026-12-07-writer-clean-verbatim.md). Two were seen by the non-live STT-3.7 work; the third is issue #306.

## A spoken "new line" is one line break

The writer wrote "Thanks for the update. New line. I will review the draft tonight." as two paragraphs (seen on non-live STT-3.7, and again here in 1 of 1 calls to GPT-6 Luna). `ValidationGate.keepingSpokenLineBreaks` now runs before `EmailLayout`, in the app and in promptdump. It finds each line break the speaker said, using `SpokenMarks.layout` on the transcript (so "a new line of shoes" and other nouns don't count), and remembers the word before and after it. A blank line the writer left between those same two words becomes one line break. "New paragraph" and the writer's other paragraphs stay, and so does a blank line whose two words also stand around a spoken "new paragraph" (Codex on #309).

## "No, wait" with a comma

STT-3.7 writes "Ask Smith. No, wait, ask Jones." The cue check took the comma inside "No, wait" for two clauses and missed the correction. With "Smith is available." in the field it asked the writer again and then rejected both answers, so the transcript went in tidied. "No, wait" and "Wait, no" are now one cue with a comma inside; any other cue with a break inside ("Actually, no, I haven't") is still two clauses, and a sentence break still splits every cue.

Not changed: STT-3.7 also writes a cut-off word with a hyphen ("Deepak- no, wait, send it to Divya"). The gate already handles that case through the "wait" cue (checked), so the tokenizer stays as it was. A spelling note after a hyphenated word ("Smith- with a Y") isn't recognized as a note; that is the spelling-note code's.

## #306

- "I mean" that only fills a pause ("It's a small change, I mean, we can ship it today."), which the clean-verbatim rules drop, no longer counts as a correction the writer ignored. "I mean" corrects like for like: a replacement of at most three words ("Tag Priya, I mean, Arun, on the PR") or one that says the clause again ("Send it to Priya, I mean, send it to Arun"). Those are still caught.
- A restart the field already holds is dropped also when the writer kept an opening "So" or "Okay": field "Thanks. Can you send me", transcript and answer "So, can you send me the invoice?" → "the invoice?".

## Checked

- Linux build of `FormattingPipeline` with `ValidationGateTests` and `DictionaryTermGuardTests`: 25 tests pass. The new assertions fail on main (the "new line" test needs the new function).
- 1 paid call (GPT-6 Luna through OpenRouter, synthetic text, about $0.001): the writer wrote the "new line" dictation with a blank line, and the app's post-processing (promptdump) turned it into one line break.
- No paid eval run (no budget).

## Reviews

- Codex on #309: a spoken "new line" and a spoken "new paragraph" with the same words around them made both one line break. A blank line whose words also stand around a spoken "new paragraph" now stays.
- Neon round 1 (5240330d): 82, two Medium and four Low, all fixed in round 2. Each has an assertion that fails without its fix; the email one was checked through promptdump.
  - Medium: an "I mean" taken as a filler still hid the clause before it (a name the writer dropped there went unnoticed). Now such an "I mean" is skipped altogether.
  - Medium: the like-for-like check read the clause's first word before chained cue words and fillers ("Send it to Priya, no, I mean, send it to Arun on Monday"). It now uses the clause after them, with fillers dropped.
  - Low: the email layout ran after the line-break step and put the blank lines back; the line-break step now runs last, so a spoken "new line" wins.
  - Low: a hesitation next to a spoken "new line" ("New line. Um, I will…") hid it; hesitations are skipped on both sides.
  - Low: the replacement ate the next line's indentation and edited a copy with the original's indices; it now builds the text forward and keeps indentation.
  - Low: skipping a kept "So" broke a restart whose fragment says "so" ("I said so we"); both are tried.

## The 0.12.0 delta review (Neon 86)

The release review of cd87e64f..1a4ecc4f raised the same two problems as #306 (both already fixed here) and asked whether the other `aside` cues ("sorry", "wait", "or rather") conflict with the clean-verbatim rules. They did: the rules keep those words when they aren't a correction, and the gate took the clause before a kept one as a correction the writer ignored ("It's a small change, sorry, we can ship it today." written as said asked again, and the tidied transcript went in). An `aside` cue the writer kept with the words after it now takes nothing back unless it corrects like for like (at most three words, or the clause said again: "Ask Raghav, wait, ask Imran" kept word for word is still asked again). The release thread's two cases are tests: "We should ship it today, I mean, the tests are already green." and "Tag Priya, I mean, Arun, on the PR." → "Tag Arun on the PR.".
- Neon round 2 (056157cd): 85, one Medium and three Low, all fixed in round 3. Medium: the like-for-like check took a repeated pronoun or contraction ("It's a small change, I mean, it only touches two files"; "I'm running late, sorry, I hit traffic") for a clause said again; a clause opening with a pronoun now counts as said again only with the word after it too (and the next one after a contraction such as "it's"). Low: the replacement's length now starts after fillers ("I mean, so, we can ship it"); a kept aside followed by three words is content (the bound is two words); a restart after two kept fillers ("Okay, so we") tries every number of them.
- Codex on fa488be7: a longer correction said another way ("Send it to Priya, I mean, forward it to Arun." → "Forward it to Arun.") counted as a filler, so the dropped "Priya" looked lost. When the writer dropped the clause before, down to its last word, its words now count as taken back.
- Neon round 3 (fa488be): 92, no High or Medium, two Lows. Fixed both: the kept-aside guard now stops at the end of the cue's sentence (a trailing "okay." no longer reaches into the next sentence), and it applies whenever the aside was kept (`!dropped`), so a kept "sorry" followed by normalized words ("five" → "5", "we are" → "we're") is still checked like for like. Five test cases added; all five fail on fa488be. Linux run: 25 tests, 0 failures.
- Codex on 4fde030 (P2): round 3's like-for-like guard let "Send it to Priya, I mean, forward it to Arun." → "Send it to Priya, forward it to Arun." through. A replacement that shares at least two words, and at least half, of the clause it replaces now counts as like-for-like ("it to"); the pause-filler cases share at most one word. The test fails on 4fde030. Held locally for the next review round, so the branch is pushed once per round.
- Neon round 4 (cb04833): 82, two Mediums, both in the new code. (1) `shared` counted contraction tails ("I'm" → i, m) and repeated words, so "It's pretty small, I mean, it's only two files." counted as a correction. Shared words now count once, and contraction tails and "t" don't count. (2) The taken check looked only at the clause's last word: "Ask Priya to send it, I mean, Arun should review it." → "Arun should review it." was missed ("it" is still written), and "Tell Devika, I mean, we can ship it today." → "Tell her, …" hid the missed name. Now a clause counts as taken back only when every word said only in it is gone from the answer. Eight new cases, all failing on cb04833. Linux run: 25 tests, 0 failures. r3 Lows and the Codex P2 case: closed per round 4.

## Follow-up #324 closed; known limit of the field check (2026-12-07)

#309 merged at Neon 94 (73b23326). Its round-5 Lows went to #324 (branch gate-rephrase-lows). That PR was reviewed ten times: Neon scored 96, 82, 78, 78, 76, 72, 82, 84, 91, 96 and 93. Codex and CodeRabbit added more findings along the way. The release owner closed it without merging, because the final pass (r10 on 6f19d64) still found a case where it hid a dropped field name. The rule was to close #324 on any unsafe finding, with no further round. The branch keeps every attempt and test, and the PR's close comment lists them.

**Known limit (stays on main).** #309's check for a longer "I mean" correction said in other words (`ValidationGate.writesAgainWithoutField`) decides from absence: when the words said only in the clause before "I mean" are gone from the answer, it counts the clause as taken back and stops watching its names. When the writer keeps that clause but rewrites its own words, a dropped field name in it isn't caught. Ways the writer can rewrite them:
- a pronoun for a name ("Tell Devika, I mean, we should tell everyone." → "Tell her, …");
- a contraction or number written another way;
- a spelled-note name written as spelled;
- the clause's words appearing elsewhere in a later correction.
The writer prompt's rules on names are the main guard. This check is the backstop, and a miss costs a wrong name in the text, not invented content.

**Cases measured on main (73b23326).** Each slips through:
- "Tell Devika, I mean, we should tell everyone." → "Tell her, we should tell everyone.", with Devika in the field.
- "Don't tell Devika, I mean, …" → "Do not tell her, …".
- "Tell Devika privately, I mean, we should tell everyone, no, ask everyone." → "Tell her in private, ask everyone."
- "Please tell Devika, I mean, …" after a field ending "please tell" → "her, …".
- Neon's r10 L1: "Tell Devika privately, I mean, we need to go. Ask Rohan to tell Arun, I mean, Arun should review it." → "Tell her in private, we need to go. Arun should review it."

**What worked on the branch, if this is picked up again.**
- Don't infer a rewrite. Every attempt to match contractions both ways hid a name in some new case.
- Never take a clause back when it holds a word the writer may reshape: an auxiliary, "not", an n't stem, a number, or a spelled-note name.
- Require at least two gone words, at least one of them not a name, and not counting "and" or "or".
- Keep the clause when one of its words is written more often than it was said elsewhere, counting spelled forms.
- Judge rephrased clauses after every cue, last first.
- Left out restarted field words.
- The remaining gap: a later rephrased clause that stays still counts as "said elsewhere" for an earlier one. Neon's suggested fix is to leave every rephrased clause span out of `rest`.
- Paid writer-model calls for #324: none.
