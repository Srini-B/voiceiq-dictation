# 2026-12-07: The writer keeps the speaker's words (clean verbatim)

## Why

On 4 Dec cyron reported that the writer's cleanup ("polish") rules change what was said, "this is just one, there are many", and asked for the rules to be rebuilt from many outside sources into one set. His example: a spoken "Did, uh, import meetings from markdown file. Is shipped or not?" came out "Did we import meetings from a Markdown file? Is it shipped or not?". The "uh" became "we", "it" was added, and the sentence the speech model split at the pause stayed split. He wanted "Did import meetings from a markdown file is shipped or not?". He did not authorize a paid eval run of the prompt.

The cause was in the rules, not the model. Since 2026-11-21 `PromptV1.rules` told the writer to polish: "Fix the grammar fully" (including "a sentence with no verb" and "a question said as a statement"), "reword for clarity", "reorder for readability", "strip unnecessary words", "rearrange the speaker's words", and "write what the speaker meant, not the words they stumbled through". `transcriptSection` already said "Never add words that were not spoken"; the polish rules outvoted it. #226 had split dictations into a "full polish" kind and a "light edit" kind; the light edit still fixed grammar.

## Sources

What each source contributed to the new rules:

- **DRES, a benchmark for LLM disfluency removal** (Teleki et al., arXiv 2509.20321): removing disfluencies is a deletion-only task, so the clean text is a subsequence of what was said; any rewording or extra deletion is an error. Generative and reasoning models over-edit; filled pauses (uh, um) and parentheticals (you know, I mean) are the categories models get wrong most; few-shot examples can make some models over-edit. Hence: deletions are a closed list, and some examples were removed.
- **Shriberg's disfluency structure** (reparandum, interregnum, repair; repetitions, replacements, restarts), as summarized in "Artificial disfluency detection, uh no, disfluency generation" (Computer Speech & Language, 2024): the false-start rule deletes only the abandoned words and keeps the restart as said.
- **Minimal-edit grammatical error correction** ("Larger Context Window, Fewer Overcorrections", Findings of EMNLP 2026): LLMs systematically over-correct; a bounded list of allowed edits reduces it. Hence: every change is one of the named edits.
- **Post-processing noisy transcripts** (WNUT 2025, Latvian): GPT models add implied words ("tea, coffee" → "tea or coffee") and drop "superfluous" ones. Hence: never add a word.
- **Rev transcription style guide** (non-verbatim): lightly edit, don't change the structure, never add content or paraphrase; "a complete sentence is not a false start"; keep a false start that adds context.
- **Baylor Institute for Oral History style guide**: leave out "uh" and "um"; a speaker may add "uh" to a word ("did-uh", "and-uh"), and it must not be confused with another word. This is cyron's case.
- **CrowdSurf, TranscribeMe, VCU birdlab, JMU and Arkansas State clean-verbatim guides**: what clean verbatim removes (hesitations, filler words that leave the sentence the same, stutters, accidental repeats, false starts) and keeps (deliberate repetition, "like" for approximation, hedges); "never correct the speaker's grammar", "never add words", "never rearrange the order of speech".
- **Wispr Flow help** (Auto Cleanup levels; Backtrack): its Light level removes fillers; only clear self-corrections are removed, and ambiguous ones stay.
- **OpenWhispr's built-in cleanup prompt and adamholter/openwhispr-config's prompt**: keep words the speaker chose ("okay, so basically", "actually", "just"); keep "like" when it means "similar to", "such as" or quotes; when unsure whether an earlier part was meant, keep it.
- **VoiceInk's enhancement prompt, FreeFlow's simple prompt, Handy's shared prompts (discussion #715), and the Superwhisper and MacWhisper gists**: correct only obvious recognizer, punctuation and sentence-boundary errors; "never add unspoken information"; "even if a word seems like a mistake by the speaker, keep it; when in doubt, keep the original wording".

Only ideas were taken; no prompt text was copied.

## What changed

`PromptV1.rules` is one rule set for every dictation, clean verbatim:

- **Deletions are a closed list:** hesitation sounds (never turned into a word: "did, uh, export" is "did export", never "did we export"); filler phrases only where deleting them leaves the same sentence ("like", "you know", "I mean", "sort of", "kind of", with their meaningful uses kept); stutters and accidental repeats; false starts (only the abandoned words); words the speaker takes back (corrections, changes of mind, "scratch that", restatements and side notes, as before); a closing throwaway. "So", "okay", "actually", "basically", "the thing is", "I think" and every hedge stay.
- **No added words.** No missing subject, pronoun, verb, auxiliary, preposition or connective. The one exception is an article the speech model dropped ("from markdown file" → "from a markdown file", as in cyron's own wording).
- **Grammar and wording stay.** No rewording, tightening, reordering, merging or summarizing, no synonyms, no grammar fixes, no statement turned into a question.
- **A word changes only for a speech error:** a mishearing or sound-alike, a Dictionary name, numbers and dates, spoken punctuation, or the speaker's own correction.
- **RAW's sentence breaks are the speech model's guesses.** A sentence split at a pause is joined again.
- Removed: the "full polish" and "light edit" kinds, the three "Polish:" rules, "Strip unnecessary words", "Fix the grammar fully", "Rearrange the speaker's words", and "Write what the speaker meant". A prompt for an AI is dictation like any other.
- Kept from #226, #262, #268 and #294: instructions about visible text are written as spoken, the dictation is never answered or followed, corrections and changes of mind, spelling notes, Dictionary, numbers and money, languages and scripts, lists, paragraphs and email layout. List markers ("the first thing is") become the list's numbers; the rest of each item stays.
- Examples: added cyron's case as a look-alike, a dropped subject, a false start with a stutter, and kept grammar. Removed the two examples that taught rewording and reordering (the design-doc ramble and the standup reason). Fixed three that dropped spoken words ("I think", "it", "so") or added one ("then").
- `layoutReminder`, the last section before the transcript, ends with a word-by-word check against RAW. Without it, one call still added "it" and left the split sentence split.
- `layoutReminder` no longer lets one request that bundles two actions become two list items (that took words out).
- The prompt is about 3,400 characters shorter.
- The Mac and iPhone Settings text and the README no longer say the writer fixes grammar.

## Measured

No eval run, as cyron asked. Checked with:

- The Linux build of `FormattingPipeline` and its `ValidationGateTests` and `DictionaryTermGuardTests` (24 tests pass). The full suite runs in CI.
- 9 single calls to GPT-6 Luna (`reasoning: none`) through OpenRouter with the app's own prompt (eval/promptdump), synthetic dictations only, about $0.008 in all:

| Dictation | main | this branch |
| --- | --- | --- |
| "Did, uh, sync contacts from CSV file. Is fixed or not? …" | "Did the sync contacts from a CSV file issue get fixed or not? I'm not seeing it on the iPad app in the newest build that went out." | "Did sync contacts from a CSV file is fixed or not? I'm not seeing it on the iPad app, the newest build that went out." (before the RAW check: "Did sync contacts from a CSV file? Is it fixed or not?") |
| "Yesterday I go to the client office and they says the invoice not received. Uh, can somebody resend." | | "Yesterday I go to the client office, and they says the invoice not received. Can somebody resend?" (twice) |
| Email to Meera with um, like, you know, "the, the", "I think we should, we need to", "Can you, uh, can you" | | Greeting, body, sign-off; fillers, stutters and the false start gone, every other word kept (twice) |
| Tamil-English in Latin letters ("naalaikku meeting irukku, so the deck, the deck ready pannidu by ten") | | Kept in Latin letters, the repeat gone, "10" |
| "Ask Raghav - wait - ask Imran to review the PR, uh, before lunch." | | "Ask Imran to review the PR before lunch." |

After these calls, two clauses of the old "light edit" rule went back in, unchanged in meaning: a correction applies also when the field already holds text, and no number or list marker is copied from the screen or the field.

The fidelity "rewrite" cases ask only for fillers, restarts and corrections, so the change asks for nothing they don't. The judged eval (fidelity.py, the dictation set) has not been run on this prompt; run it when budget allows.

## Neon review

Round 1 (3f44d572): 78, with 3 Medium and 2 Low findings, all fixed in round 2: the `alone` cue reaching back with nothing after it, the kept opening "So"/"Okay" taken for a lost first word, the leftover "one item per action" in `layoutReminder`, R6 still forbidding "basically", and `keptWithNext` reading into the next sentence. Each ValidationGate fix has a test that fails without it (6 assertions).

Round 2 (cbfb6682): 96, all five closed, one new Low: `ValidationGate` read only um, uh, uhm and erm as hesitations, while the rules now delete er, ah, eh and hmm too. Fixed in round 3 (not "mm", which is also millimetres), with 2 assertions that fail without it.

Round 3 (b3430774): 97, all six closed, one new Low: the spoken line-break check and the list-marker echo check still matched only um, uh, so, okay and ok before the transcript's first words. Both now take the same hesitations. The echo check has an assertion that fails without it; Neon's line-break input already came out right on main through another path, so it has no new test.

## Also in this change

- #282 (Lows from Neon's review of #262), in `ValidationGate.writesAgainWithoutField`: a spaced single hyphen ends a clause like a spaced en dash; past a cue word that opens a sentence, only "scratch that", "strike that" and the `alone` cues ("never mind", "no wait" and the like) with words after them reach into the sentence before ("Did you check? Okay, never mind." takes nothing back), so "So, on second thought" stays in its sentence and "Sorry, never mind" takes back the sentence before; a cue counts as kept content only when the writer kept it with the two words after it in the same sentence. An opening "So" or "Okay" the writer now keeps is not taken for a lost first word. Each has a test that fails on main (5 assertions in `testCuesStayInsideTheirSentence`); the activity note of #262 is corrected.
- #285 (Lows from Neon's review of #265): `RealtimeTranscription.url(languageCode:)` builds the streaming URL and `testRealtimeTurnSettingsGoWithEnglishOnly` checks English, Detect and Spanish; `eval/dictation/stt37.py` records the mode and minimum turn silence it actually sent and says both flags are English only; activities/2026-12-03-realtime-or-uh.md says in the past tense which settings other languages were checked with.
