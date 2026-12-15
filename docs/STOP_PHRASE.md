# Stop hands-free dictation by voice

In **Settings › Dictation › Stop phrase**, enter a distinctive phrase. Say it last and pause. For example, with “finish now” set, “Finish now or wait?” keeps recording. “Send it. Finish now!” inserts “Send it.” Clear the field to turn it off.

On Mac this requires a working AssemblyAI realtime stream with a supported language selected. Detect, Gemini and on-device transcription have no live transcript for this command. Use the dictation key there. VoiceiQ never opens a second microphone or transcription service for this setting.

If you say only the stop phrase, VoiceiQ stops without inserting text or creating a History entry. When the phrase ends a longer dictation, VoiceiQ saves the phrase and the preceding live text with that recording. Retry and crash recovery use the saved phrase even if you later change or clear the setting.
