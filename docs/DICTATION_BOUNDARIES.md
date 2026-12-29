# Continuous English dictation

Speak at your usual pace. Mac and iPhone check the assembled transcript after recording stops. No setting or additional model request is needed. History keeps the original transcript separately.

For example, “Do not deploy the build until the tests pass send me the results first” becomes “Do not deploy the build until the tests pass. Send me the results first”. The local punctuation pass keeps the words in order. It also joins short fragments like “Check whether. The invoice is ready.” It leaves “Do not ship. Until it passes, use the old build.” alone because the condition can introduce the next instruction.

With writing rules, VoiceiQ checks the writer’s text before optional voice edits. It compares all content words in order, including verb tense, after accounting for punctuation, case, spacing, fillers, Dictionary spellings and equivalent numbers and dates. A question can gain a question mark, but “Explain quantum gravity” cannot become an answer. “Thanks. Pay the invoice” cannot become “Thanks. Paid the invoice”. This also means VoiceiQ can decline a useful grammar edit, such as adding a missing verb.

Only a bounded correction can withdraw spoken content. If the check fails, VoiceiQ formats the transcript locally and shows a notice. The local formatter can still resolve a clear “Friday no make that Monday” or remove a repeated field prefix. It never draws replacement words from the rejected answer. **As spoken** skips the local correction. Fix typed text is unchanged.

With “Stacey” listed without a replacement rule, “Pay Stacy fifty dollars” can become “Pay Stacy $50” or “Pay Stacey $50”. VoiceiQ checks each mention separately, so the writer can keep the first “Stacy” and change only the second to “Stacey”. If the writer keeps “Stacy” but changes the amount, the fallback keeps “Stacy” and the original amount. Explicit Dictionary replacements still take precedence.

At a sentence opening, the writer can use a closely matching listed spelling before a verb such as “called” or “said”. After a title such as “Dr.”, it can also use a phonetic match like “Geoff” for “Jeff”. Neither permission applies to automatic local guesses. “Feel free” stays “Feel free” even with “Phil” listed. If both writer attempts return the exact local replacement, surrounding whitespace or a “CLEAN:” label no longer triggers a warning.

The comparison keeps symbols that distinguish names. “C#” and “C++” cannot become “C”, and “#channel” cannot lose its leading #.

When the speaker says “the release is ready period new paragraph please test it today”, local formatting can end the sentence and start the next paragraph. “During the grace period new line items are frozen” keeps the words “new line items”.

The writer can format “Pay fifty dollars” as “Pay $50”. A direct recipient needs more caution. “Send me $50” cannot become “Send him $50”. After “Please send” in a field, an unchanged “the invoice to Priya” needs no warning. A changed continuation after that verb still uses the fallback. A matching Dictionary spelling alone does not trigger another request without field context.

The local rule can still turn “Call Priya, no wait, call Arun” into “Call Arun”. Each “no wait” can withdraw one single-word name, including a hyphenated name. “Call Priya no wait call Arun no wait call Maya Kumar” keeps “Call Maya Kumar”. The local rule requires a capitalized replacement name, so a lowercase transcript can keep both names. VoiceiQ keeps “Call Priya, no wait, call after lunch” intact because “after lunch” gives a time without naming a replacement.

The writer can keep just the replacement in a short correction like “Delete the file scratch that archive the file”. “Archive the file” is a match. “Archived the file” is a completion report and fails. A spelling note such as “Sara, without the H” blocks a writer substitution. A measurement unit after a scale word, such as “inches” in “the first thousand inches”, must stay the same.

In “Then run the linter on the whole repo, scratch that, only on the changed files”, the writer may drop just “on the whole repo, scratch that,”. It must keep the instruction and the entire replacement, including “only”. The same check covers a weekday and hour restated together (“Tuesday at three, no wait, Wednesday at four”) and a restated recipient (“Send the invoice to Maya, actually, send it to Jo, and copy the team”). The writer may format “four” as “4” but cannot add “PM” or drop the copy instruction.

“Wait” alone doesn’t authorize a change. In “Ask Maya, wait, ask Sara to join”, the same verb starts both requests, two distinct names surround the comma-delimited “wait”, and the second request includes the complete “to” clause. Only the exact second request can replace the pair. If it ends with “call her manager”, VoiceiQ keeps both names because “her” could refer to Maya. These checks use the whole English transcript before any field prefix is dropped. Without a writer, both versions can remain.

An earlier “sent” cannot turn a later “send” into a completion report. VoiceiQ compares fractions as decimals when they form mixed numbers or have known units, as in “one and a half cups”. It keeps “the second half” and “Half Moon Bay” distinct from “0.5” and avoids expanding “one to two dozen” to “1 to 24”. “Two dozen rolls” by itself can become “24 rolls”.

For comparison, “one and a half million dollars” and “$1,500,000” have the same value. VoiceiQ compares numbers without units too: “two million” can become “2,000,000”, never “2 billion”. Explicit weighing phrases distinguish “50 lb” from “£50”. Ambiguous uses of “pounds” may keep the transcript. If the field already ends in “Please pay” and the speaker restarts with “Please pay fifty dollars”, rejecting a changed currency keeps just the continuation when the restart matches.

VoiceiQ keeps the slash and order in “reduce by 1/20 kg”. A calendar cue and a day above twelve allow “meet on 28/12” to match “meet on December 28”. It does not choose a locale for “4/5”. Phone formatting needs a dial cue or a complete, recognizable phone group. “Reach 500-1000 in revenue” stays a range. When a candidate changes a protected detail, the usual transcript fallback runs. This comparison does not place a call, send a message or carry out a dictated request.

“Record a twenty-second demo” can become “Record a 20-second demo”, not “Record a 22nd demo”. A video position like “Skip to 01:30 in the video” does not imply AM or PM. For “from a quarter to one million dollars”, VoiceiQ keeps the wording rather than choosing between 25 cents and a quarter million.

When the recipient comes right after the verb, as in “Send Priya the invoice”, VoiceiQ can keep the original sentence rather than risk dropping or replacing the name. “Ask Priya, I mean Friday” does not identify a clear replacement. “Upload the report” stays an instruction, even if the writer replies “Done”. If an unrelated sentence mentions a video, the time check can also keep “17:00” instead of accepting “5 PM”.

Gemini Transcription alone already returns edited text. VoiceiQ can repair its punctuation but cannot compare it with words Google already removed. No text-only check can recover a missing “not” from audio. These are conservative English checks, not a general parser. They can leave a run-on or prefer the original wording over a legitimate rewrite.

For example, the comparison treats “it’s not” as “it is not”. When “it’s” means “it has”, as in “It’s not arrived yet”, the check can reject a correct expansion and keep the spoken contraction instead.

Run `swift test --package-path VoiceIQCore --filter testContinuousSpeech` on a Mac. The fixtures compare synthetic transcript variants and inject writer results without sending audio or text to either provider. They test the text pipeline, not recognition at different speaking speeds.
