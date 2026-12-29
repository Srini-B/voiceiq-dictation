# Check every spoken word before accepting a writer edit

The combined 0.30.0 review scored 72 on 6627405a. Checking selected verbs and recipients missed ordinary substitutions, replies and changes of tense. On the Mac mini, the service returned all 17 example edits in the injected-writer test, both with an empty prefix and after “Start here.” Ten unchanged continuations produced a warning. Three read-backs with rich-text typography failed to confirm an insertion. No cloud speech service or personal audio was used.

The new comparison keeps the ordered content words through number, unit, date and spelling normalization. It retains the bounded correction checks. A grammar edit that inserts an article, changes a verb or moves a question auxiliary now loses to the transcript. The tests for those edits now require a refusal. A similar spelling without a Dictionary rule is no longer enough to change a name. The local fallback still resolves an explicit correction and removes a repeated field prefix. The field retry path is unchanged.

The paste check compares both snapshots and the requested text with the same space and quote substitutions. Restyling selected text alone still cannot confirm delivery. This does not alter the write, retry or Return policy.

The second offline replay against 6627405a changed 3 of 1,468 table outputs. It declined “Send **the** invoice”, “**The** report **is** ready” and deletion of “and” in “I paid 10, and half was refunded.” All 1,485 calls and deadlines matched. Of 162 saved proposals, 11 more fell back: three name substitutions, two numbered lists that lost “and” and six retrospective layouts that removed opening words or verbs. All eight reference cases passed. No new hard-rule failures against v0.29.1 across these 170 observations. Both field restarts and nine local-only traces matched main.

The full Core run caught a separate layout refusal: “Hello comma Ada new line I'll call period”. When local punctuation parsing leaves those commands as words, the check now expands the writer’s punctuation back to spoken commands and requires an exact match before optional Neutral Voice processing.

Neon scored the first PR revision 84. It closed the four combined review findings but found missed Dictionary spellings, a noun mistaken for a layout command and a spaced fractional second. The Mac reproduced the Dictionary and noun failures in 17 assertions. The field trace showed the retry returned the exact same explicit spelling before the comparison ran. The fallback now suppresses that warning only if both answers equal the explicit replacement and the locally formatted result. It still inserts the local result.

The layout check and local fallback share the exclusions for “new line items” and “new line workers”. The previous fallback left “period new paragraph” in the text with no writer and with a rejected writer. The new path renders the mark and break together before ordinary punctuation formatting.

All 50 focused tests passed serially. Against d378223f, the table retained 551 of 554 writer edits and the saved set retained 105 of 122. The six additional refusals were all `clean_punct`: each writer omitted the paragraph, and all six local results matched the expected two paragraphs and exclamation mark. No call or deadline changed. All 68 D4 observations passed the applicable hard rules, as on v0.29.1. This is an offline comparison, not a new blind score.

The second and final PR review scored 82 on 0cbbad80. It closed the original examples but found that listing “Stacey” could still change an agreed “Stacy” and lose the writer’s amount formatting. The release owner limited the fix to that issue and the matching field retry. Spelling around retained cues, a literal layout noun blocking a separate paragraph, and multiword recipient formatting remain deferred. The combined release review is the next Neon gate.

The new test failed 17 assertions before the fix. It passed in the 51-test focused run and twice alone. The comparison now counts spelling substitutions only where the candidate loses the spoken spelling and gains the listed one. The field check uses the same match. The fallback keeps agreed spellings even when a wrong amount disqualifies the answer. All 1,649 existing replay records matched 0cbbad80, including calls, deadlines and the 42 unsafe refusals. No new D4 hard failures against v0.29.1.

Bot review caught two more cases on 89b20cba. Counting names alone assigned a second-mention edit to the first “Stacy”, and the writer could lose the # in C# without warning. Both reproduced on the Mac before the fixes. The comparison now follows each mention in order and treats # like +. All 51 focused tests and both direct repeats passed. A bare # and a Markdown heading stayed identical in both field contexts. The 1,649 replay records still matched 0cbbad80.

## Writer-confirmed names at sentence openings

The second combined gate scored 86 on 90b2a5c8. The Mac reproduced 16 assertions for listed names and two warnings for wrapped Dave → David replacements. On v0.29.1, Dr. Jeff → Dr. Geoff worked in both fields and Stacy → Stacey worked only in the empty field. That tag also allowed “Feel free” → “Phil free”. Restoring the old behavior would lose that protection.

The fix requires the writer to use the listed spelling at the matching occurrence. Sentence openings require a close spelling and a subject context. Recognized titles allow a phonetic match with or without a period. The 78 focused tests and both direct repeats passed. All 1,649 offline records matched 90b2a5c8, including calls, deadlines and the 42 unsafe refusals. No new D4 hard failures against v0.29.1. The release owner reserved Neon review for the combined release gate.
