# Continuous English dictation

Speak at your usual pace. Mac and iPhone check the assembled transcript after recording stops. No setting or additional model request is needed. History keeps the original transcript separately.

For example, “Do not deploy the build until the tests pass send me the results first” becomes “Do not deploy the build until the tests pass. Send me the results first”. The local punctuation pass keeps the words in order. It also joins short fragments like “Check whether. The invoice is ready.” It leaves “Do not ship. Until it passes, use the old build.” alone because the condition can introduce the next instruction.

With writing rules, VoiceiQ checks the writer’s text before optional voice edits. It compares negations, conditions, questions and explicit weekday corrections, allowing spelling variants and equivalent amounts such as “one point five million dollars” and “$1.5 million”. If the check fails, VoiceiQ uses the existing on-device fallback and notice. A clear “Friday no make that Monday” is a correction, separate from punctuation. **As spoken** skips these fallback edits. Fix typed text is unchanged.

Gemini Transcription alone already returns edited text. VoiceiQ can repair its punctuation but cannot compare it with words Google already removed. No text-only check can recover a missing “not” from audio. These are conservative English checks, not a general parser. They can leave a run-on or prefer the original wording over a legitimate rewrite.

For example, the comparison treats “it’s not” as “it is not”. When “it’s” means “it has”, as in “It’s not arrived yet”, the check can reject a correct expansion and keep the spoken contraction instead.

Run `swift test --package-path VoiceIQCore --filter testContinuousSpeech` on a Mac. The fixtures compare synthetic transcript variants and inject writer results without sending audio or text to either provider. They test the text pipeline, not recognition at different speaking speeds.
