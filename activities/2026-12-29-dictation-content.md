# Check every spoken word before accepting a writer edit

The combined 0.30.0 review scored 72 on 6627405a. Checking selected verbs and recipients missed ordinary substitutions, replies and changes of tense. On the Mac mini, the service returned all 17 example edits in the injected-writer test, both with an empty prefix and after “Start here.” Ten unchanged continuations produced a warning. Three read-backs with rich-text typography failed to confirm an insertion. No cloud speech service or personal audio was used.

The new comparison keeps the ordered content words through number, unit, date and spelling normalization. It retains the bounded correction checks. A grammar edit that inserts an article, changes a verb or moves a question auxiliary now loses to the transcript. The tests for those edits now require a refusal. A similar spelling without a Dictionary rule is no longer enough to change a name. The local fallback still resolves an explicit correction and removes a repeated field prefix. The field retry path is unchanged.

The paste check compares both snapshots and the requested text with the same space and quote substitutions. Restyling selected text alone still cannot confirm delivery. This does not alter the write, retry or Return policy.

The second offline replay against 6627405a changed 3 of 1,468 table outputs. It declined “Send **the** invoice”, “**The** report **is** ready” and deletion of “and” in “I paid 10, and half was refunded.” All 1,485 calls and deadlines matched. Of 162 saved proposals, 11 more fell back: three name substitutions, two numbered lists that lost “and” and six retrospective layouts that removed opening words or verbs. All eight reference cases passed. No new hard-rule failures against v0.29.1 across these 170 observations. Both field restarts and nine local-only traces matched main.

The full Core run caught a separate layout refusal: “Hello comma Ada new line I'll call period”. When local punctuation parsing leaves those commands as words, the check now expands the writer’s punctuation back to spoken commands and requires an exact match before optional Neutral Voice processing.
