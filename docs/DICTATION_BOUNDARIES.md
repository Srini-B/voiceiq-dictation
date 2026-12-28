# Continuous English dictation

Speak at your usual pace. Mac and iPhone check the assembled transcript after recording stops. No setting or additional model request is needed. History keeps the original transcript separately.

For example, “Do not deploy the build until the tests pass send me the results first” becomes “Do not deploy the build until the tests pass. Send me the results first”. The local punctuation pass keeps the words in order. It also joins short fragments like “Check whether. The invoice is ready.” It leaves “Do not ship. Until it passes, use the old build.” alone because the condition can introduce the next instruction.

With writing rules, VoiceiQ checks the writer’s text before optional voice edits. It compares negations, conditions, questions and explicit weekday corrections, allowing spelling variants and equivalent amounts such as “one point five million dollars” and “$1.5 million”. If the check fails, VoiceiQ uses the existing on-device fallback and notice. A clear “Friday no make that Monday” is a correction, separate from punctuation. **As spoken** skips these fallback edits. Fix typed text is unchanged.

“Call Priya, no wait, call Arun” becomes “Call Arun”. The correction starts at a clause boundary and requires a repeated contact instruction. An adjacent condition or negative instruction stays in place. The writer can separate “No, thanks” into “No. Thanks”, but cannot split “No changes” in the same way. The amount check also covers affirmative statements: “Pay fifty dollars” can become “Pay $50”, but not “Pay $15” or “Pay €50”.

Each “no wait” can withdraw one single-word name, including a hyphenated name. “Call Priya no wait call Arun no wait call Maya Kumar” keeps “Call Maya Kumar”. The local rule requires a capitalized replacement name, so a lowercase transcript can keep both names. VoiceiQ keeps “Call Priya, no wait, call after lunch” intact because “after lunch” gives a time without naming a replacement. After a contact correction the check compares the recipient, the attached time and the surrounding instructions. “At noon” can become “at 12 PM”, but “at midnight” or an extra instruction triggers fallback. This stricter comparison can keep the original wording instead of a legitimate rewrite.

For comparison, “one and a half million dollars” and “$1,500,000” have the same value. Explicit weighing phrases distinguish “50 lb” from “£50”. Ambiguous uses of “pounds” may keep the transcript. If the field already ends in “Please pay” and the speaker restarts with “Please pay fifty dollars”, rejecting a changed currency keeps just the continuation when the restart matches.

Gemini Transcription alone already returns edited text. VoiceiQ can repair its punctuation but cannot compare it with words Google already removed. No text-only check can recover a missing “not” from audio. These are conservative English checks, not a general parser. They can leave a run-on or prefer the original wording over a legitimate rewrite.

For example, the comparison treats “it’s not” as “it is not”. When “it’s” means “it has”, as in “It’s not arrived yet”, the check can reject a correct expansion and keep the spoken contraction instead.

Run `swift test --package-path VoiceIQCore --filter testContinuousSpeech` on a Mac. The fixtures compare synthetic transcript variants and inject writer results without sending audio or text to either provider. They test the text pipeline, not recognition at different speaking speeds.
