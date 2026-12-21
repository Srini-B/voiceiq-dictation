# Stop hands-free dictation by voice

In **Settings › Dictation › Stop phrase**, enter a distinctive phrase. Say it last and pause. For example, with “finish now” set, “Finish now or wait?” keeps recording. “Send it. Finish now!” inserts “Send it.” Clear the field to turn it off.

Say the whole phrase without a long pause between words. VoiceiQ checks the end of each completed utterance. If you ask “When will the race finish?” and then ask “Now?” after a pause, the two questions stay separate. Capitalization and surrounding punctuation don't matter. A phrase like “stop” won't match “non-stop” or “example.com/stop”.

Straight and curly quotes and apostrophes match the same command. For example, `that's all` matches `that’s all`. VoiceiQ removes quotes around the command and keeps punctuation before it. Both `She said "yes," finish now.` and `She said "yes," "finish now."` leave `She said "yes,"`. Even if the transcript ends with an extra quote, `She said "yes." Finish now."` leaves `She said "yes."`.

In Chinese and Japanese, pause before the phrase so it starts a new utterance, or separate it with a space or punctuation. With “停止” set, “停止。” stops recording and `发送报告，停止。` leaves `发送报告，`. Without a separator, “发送报告停止。” keeps recording.

On Mac, choose **Settings › Dictation › Cloud › Transcription › Live**. With AssemblyAI, select an STT-3.7 language such as English. Detect and Universal-2 upload audio as you speak in Live but can't detect a stop phrase. With Gemini, both writing options support the phrase, including with Detect. Google limits live sessions to 10 minutes.

Use the dictation key in Standard, on device, or if the stream disconnects or expires. Recording continues even when the live connection ends. The phrase never starts another stream. On iPhone, stop manually in both modes.

Gemini Live uses the stream's text only when Google confirms the final words and the end of the last audible speech. VoiceiQ checks the average power of each 10 ms of audio so a brief, quiet key click need not trigger a second transcription. If speech continues past the confirmed point, VoiceiQ transcribes the recording instead.

If you start speaking again before Gemini sends a final transcript for the previous phrase, VoiceiQ closes the stream and keeps recording. Stop manually. VoiceiQ then transcribes the recording. An empty Verbatim result, such as a breath, counts as a completed phrase and leaves earlier words intact.

If you say only the stop phrase, VoiceiQ stops without inserting text or creating a History entry. When the phrase ends a longer dictation, VoiceiQ saves the phrase and the preceding live text with that recording. Retry and crash recovery use the saved phrase even if you later change or clear the setting.
