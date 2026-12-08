# Field text written twice (2026-12-08)

cyron reported (Mac, History): with a few lines already in a field, the next dictation inserted those lines again before the new sentence. History showed "What you said" as only the new sentence ("App supports only PDF, right? Even if it is a document of other type, it won't open, right?") and "Written" as the field's line ("Are we sure we are unable to open the short SharePoint link? And what is the issue with the renamed file? It is still a file, right?") followed by it.

## Cause

The writer copied the field's text (sent as context, `PromptV1.fieldContext`) into its answer, and the guard meant to catch that let it through. `ValidationGate.droppingEcho` compared the answer's start only with the last 80 characters of the field, and its whole-earlier-line check skips the line the cursor is on. cyron's field was one line of about 130 characters, so neither check matched, and `writesAgainWithoutField` doesn't look for added text. Nothing after the gate adds field text, so the copy came from the writer.

The Mac app and the iPhone app both send their writer answers through `AssemblyAITranscriptionService`, so this happened on both.

## Fix

`droppingEcho` also drops four or more of the field's last words when the answer opens with them again, compared word by word. That catches a copy whatever its case, punctuation or line breaks, and however long the line is, back as far as the writer reads the field (300 characters). The field's closing marks the writer copied with it ("right?") go too. The copy is dropped only when the transcript shares nothing with it: not the whole, and no three words in a row (two, such as "it is", would match cyron's own dictation by chance). A copy the speaker said even part of is left to the older checks, because cutting through it could lose words the speaker said; Codex's review of #332 found five ways a partial cut did. It is kept, too, when the transcript opens with the field's last words ("No approval today." after "…there is no approval."). One gap remains: two words of the field said in the middle of the dictation are lost when the writer copies the whole field sentence. The words also stay when nothing else is written, or when the match ends inside a word ("vendor" before "vendor's").

`ValidationGateTests.testDropsTheFieldsLongTextWrittenAgain` covers cyron's field and answer, with and without a trailing space, and three lines that the writer joined into one. The old code left those unchanged, or dropped only the first line. The test also checks that a sentence the speaker really said again stays.

## Verification

Apple tests run in CI on the PR (`swift test --package-path VoiceIQCore`, xcode-27 runner). It wasn't reproduced on the signed app: the bug is in a deterministic gate over the writer's answer, and the test feeds it the writer's actual answer from cyron's History. The test AssemblyAI key has no LLM Gateway access, and there is no budget for writer prompt evals.
