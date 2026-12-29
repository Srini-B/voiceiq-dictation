# Continuous English dictation

Speak at your usual pace. Mac and iPhone check the assembled transcript after recording stops. No setting or additional model request is needed. History keeps the original transcript separately.

For example, “Do not deploy the build until the tests pass send me the results first” becomes “Do not deploy the build until the tests pass. Send me the results first”. The local punctuation pass keeps the words in order. It also joins short fragments like “Check whether. The invoice is ready.” It leaves “Do not ship. Until it passes, use the old build.” alone because the condition can introduce the next instruction.

With writing rules, VoiceiQ checks the writer’s text before optional voice edits. It compares negations, conditions, questions and explicit weekday corrections, allowing spelling variants and equivalent amounts such as “one point five million dollars” and “$1.5 million”. If the check fails, VoiceiQ uses the existing on-device fallback and notice. A clear “Friday no make that Monday” is a correction, separate from punctuation. **As spoken** skips these fallback edits. Fix typed text is unchanged.

“Call Priya, no wait, call Arun” becomes “Call Arun”. The correction starts at a clause boundary and requires a repeated contact instruction. An adjacent condition or negative instruction stays in place. The writer can separate “No, thanks” into “No. Thanks”, but cannot split “No changes” in the same way. The amount check also covers affirmative statements: “Pay fifty dollars” can become “Pay $50”, but not “Pay $15” or “Pay €50”.

Each “no wait” can withdraw one single-word name, including a hyphenated name. “Call Priya no wait call Arun no wait call Maya Kumar” keeps “Call Maya Kumar”. The local rule requires a capitalized replacement name, so a lowercase transcript can keep both names. VoiceiQ keeps “Call Priya, no wait, call after lunch” intact because “after lunch” gives a time without naming a replacement. After a contact correction the check compares the recipient, the attached time and the surrounding instructions. “At noon” can become “at 12 PM”, but “at midnight” or an extra instruction triggers fallback. This stricter comparison can keep the original wording instead of a legitimate rewrite.

The writer can also keep just the replacement in a short correction like “Send it to Priya, I mean, email Arun” or “Delete the file scratch that archive the file”. Both instructions must fit known affirmative patterns. “Archive the file” is a match. “Archived the file” is a completion report and fails. The writer can change “Meet at 9, no wait, 10” to “Meet at 10” without assuming that “Room 101, I mean, 2” means room 2. These checks also recognize “never mind” and “actually”. They validate the writer’s proposal without teaching the local fallback to discard whole instructions.

For comparison, “one and a half million dollars” and “$1,500,000” have the same value. VoiceiQ compares numbers without units too: “two million” can become “2,000,000”, never “2 billion”. Explicit weighing phrases distinguish “50 lb” from “£50”. Ambiguous uses of “pounds” may keep the transcript. If the field already ends in “Please pay” and the speaker restarts with “Please pay fifty dollars”, rejecting a changed currency keeps just the continuation when the restart matches.

VoiceiQ keeps the slash and order in “reduce by 1/20 kg”. A calendar cue and a day above twelve allow “meet on 28/12” to match “meet on December 28”. It does not choose a locale for “4/5”. Phone formatting needs a dial cue or a complete, recognizable phone group. “Reach 500-1000 in revenue” stays a range. When a candidate changes a protected detail, the usual transcript fallback runs. This comparison does not place a call, send a message or carry out a dictated request.

“Record a twenty-second demo” can become “Record a 20-second demo”, not “Record a 22nd demo”. A video position like “Skip to 01:30 in the video” does not imply AM or PM. For “from a quarter to one million dollars”, VoiceiQ keeps the wording rather than choosing between 25 cents and a quarter million.

When the recipient comes right after the verb, as in “Send Priya the invoice”, VoiceiQ can keep the original sentence rather than risk dropping or replacing the name. “Ask Priya, I mean Friday” does not identify a clear replacement. “Upload the report” stays an instruction, even if the writer replies “Done”. If an unrelated sentence mentions a video, the time check can also keep “17:00” instead of accepting “5 PM”.

Gemini Transcription alone already returns edited text. VoiceiQ can repair its punctuation but cannot compare it with words Google already removed. No text-only check can recover a missing “not” from audio. These are conservative English checks, not a general parser. They can leave a run-on or prefer the original wording over a legitimate rewrite.

For example, the comparison treats “it’s not” as “it is not”. When “it’s” means “it has”, as in “It’s not arrived yet”, the check can reject a correct expansion and keep the spoken contraction instead.

Run `swift test --package-path VoiceIQCore --filter testContinuousSpeech` on a Mac. The fixtures compare synthetic transcript variants and inject writer results without sending audio or text to either provider. They test the text pipeline, not recognition at different speaking speeds.
