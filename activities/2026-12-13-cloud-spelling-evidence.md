# Cloud Dictionary corrections on 13 December

Neon scored the dictation review 82. Two Medium findings concerned the Dictionary. The name check treated matching consonants as enough to reject a correction, even across sentences. The writer check had lost the evidence for spellings that the app resolved before the request.

On the Mac mini, `swift test --package-path VoiceIQCore --filter DictionaryTermGuardTests` failed five assertions on b5336c46. The guard returned Stacy instead of Stacey, Neil instead of Anil and Karan instead of Kiran before a new sentence. It also let the writer undo Hanna and Webb. The app and `eval/promptdump` now pass the resolved phrases to the same check.

For the signed check, compare the transcript and insertion with both engines. Check “Ask Stacy” with Stacey listed and “Call Neil” with Anil listed. Keep Karan in “Ask Karan” and Vanya in “Vanya Petrova”. List Hannah and Web, dictate the two spelling notes for Hanna and show “WMIR Webb Dock West” for the station. A transcript that already has the target spelling does not exercise a correction.
