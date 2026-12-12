# Roman letters for dictation, 2026-12-12

Blurt `334090d` added a script choice. Its `2c08bae` evaluation found that the small writer often kept the original script to preserve spoken words. We adapted its GEPA rule to override that instruction and VoiceiQ's explicit ban on transliteration. Native script adds nothing to the request.

The shared Speech picker saves the choice on this device. Keeping the rule out of synced custom rules also keeps it out of meetings. Tests compare prompt bytes and check Tamil with writing off. No paid writer eval. A live Tamil dictation still needs to confirm that the result uses Latin letters without translation.

With text before the cursor, the old word-loss check could reject both an accurate Roman answer and its retry. In Roman mode each new Latin spelling can account for one non-Latin word. The check still rejects a short answer that drops most of the dictation. It cannot judge whether the model translated a word.
