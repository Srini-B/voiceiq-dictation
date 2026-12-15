# Stop hands-free dictation by voice

In **Settings › Dictation › Stop phrase**, enter a distinctive phrase. Say it last and pause. For example, with “finish now” set, “Finish now or wait?” keeps recording. “Send it. Finish now!” inserts “Send it.” Clear the field to turn it off.

Say the whole phrase without a long pause between words. VoiceiQ checks the end of each completed utterance. If you ask “When will the race finish?” and then ask “Now?” after a pause, the two questions stay separate. Capitalization and surrounding punctuation don't matter. A phrase like “stop” won't match “non-stop” or “example.com/stop”.

Straight and curly quotes and apostrophes match the same command. For example, `that's all` matches `that’s all`. With `finish now` set, `She said "yes," finish now.` leaves `She said "yes,"` with the comma and closing quote intact.

In Chinese and Japanese, pause before the phrase so it starts a new utterance, or separate it with a space or punctuation. With “停止” set, “停止。” stops recording and “发送报告，停止。” leaves “发送报告”. Without a separator, “发送报告停止。” keeps recording.

On Mac this requires a working AssemblyAI realtime stream with a supported language selected. Detect, Gemini and on-device transcription have no live transcript for this command. Use the dictation key there. VoiceiQ never opens a second microphone or transcription service for this setting.

If you say only the stop phrase, VoiceiQ stops without inserting text or creating a History entry. When the phrase ends a longer dictation, VoiceiQ saves the phrase and the preceding live text with that recording. Retry and crash recovery use the saved phrase even if you later change or clear the setting.
