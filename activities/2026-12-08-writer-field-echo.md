# Field text written twice (2026-12-08)

cyron reported (Mac, History) that with a few lines already in a field, the next dictation inserted those lines again before the new sentence. History's "What you said" held only the one new sentence, two questions long. "Written" held the field's text, one line of three questions about 130 characters long, followed by that sentence.

## Cause

The writer copied the field's text into its answer. The field text reaches the writer as context through `PromptV1.fieldContext`. The guard meant to catch such a copy let it through: `ValidationGate.droppingEcho` compared the answer's start only with the last 80 characters of the field, and its whole-earlier-line check skips the line the cursor is on. cyron's line was longer than 80 characters, so neither check matched. `writesAgainWithoutField` doesn't look for added text. Nothing after the gate adds field text, so the copy came from the writer.

The Mac app and the iPhone app both send writer answers through `AssemblyAITranscriptionService`, so the bug affected both.

## Fix

`droppingEcho` now first tries `droppingFieldText`. It drops four or more of the field's last words when the answer opens with them again. The comparison is word by word, so case, punctuation and line breaks don't matter, and it reaches as far back as the writer reads the field (300 characters). The writer's marks right after the copied words go with them, even when it changed them ("right?" written "right."). They stay only when the field stops on a word on the cursor's line, because there they join the dictation to it (". Next sentence").

Words the speaker said are never dropped. `saidAgain` keeps the copy whole when any of these holds:

- the transcript has the whole copy (`said`);
- it has three of the copy's words in a row;
- it opens with the copy's last words ("No approval today." after "...there is no approval."), unless the answer already has them after the copy.

Hesitations don't count. The older 80-character check uses the same rule, so it can't drop what this one kept. The copy also stays whole when nothing else is written, or when the match ends inside a word ("user" before "user_id", "Fly" before "Fly.io").

Copies the speaker partly said are never cut. Codex's and CodeRabbit's reviews of #332 found six ways that cutting part of such a copy lost spoken words or left a stray quote or period.

Known limit: when the speaker repeats only two words of the field in the middle of the dictation and the writer copies the whole field sentence, those two words are lost. A two-word rule would also keep cyron's own duplicate, because his field and his dictation share "it is".

## Tests

The test fixtures copy the shape of cyron's field and dictation but use synthetic text, not his words.

- `ValidationGateTests.testDropsTheFieldsLongTextWrittenAgain` covers his case, with and without a trailing space. It also covers three lines joined into one, a field ending in a bullet, a changed mark, a field ending in a line break, and an opening word already after the copy.
- `testKeepsFieldTextTheSpeakerSaidAgain` covers each way the speaker can say the field's text again, hesitations included. It also checks that a said line keeps its quotes and that a match inside a word is left alone.

## Verification

CI runs the Apple tests on the PR (`swift test --package-path VoiceIQCore` on the xcode-27 runner). The fix wasn't reproduced on the signed app. The bug is in a deterministic gate over the writer's answer, and the tests feed that gate answers of the shape the writer gave. The test AssemblyAI key has no LLM Gateway access, and there is no budget for writer prompt evals.

Neon review (agy, gemini-4-neon-high), first pass on b9c91c00: 72/100. It found one High (the 80-character check dropped what `droppingFieldText` kept), two Mediums (hesitations broke the overlap checks; a stray period after a field ending in a line break) and two Lows (a match inside "user_id" or "Fly.io"; an opening word already after the copy). It cost 102,689 tokens, and the Gemini weekly quota went from 36.45% to 35.71% left. The Telemetry check on 2026-12-08 found it off. All five findings are fixed above.

Neon re-review on 79955475 (BASE b9c91c00): 93/100, with every earlier finding closed. It found three new Lows: a closing quote after the copy read as a mark inside a word; a filler before the spoken opening word; and stacked marks set off by spaces ("! »"). It also suggested a `.newLine` test. All four are fixed. That review cost 91,979 tokens, and the Gemini weekly quota went from 35.71% to 35.13% left.

After the re-review, five more Codex rounds found narrower cases, and all are fixed and tested. A mark after a closing bracket or symbol ("(tentatively).", "25%.") is now the writer's joining period. A writer's mark now stands for the field's mark of the same kind, so a straight quote replaces a curly one, and a field mark the writer left out is skipped. A quote that opens the dictation always stays. A field phrase the speaker said with words left out ("Invoice due tomorrow") keeps the copy when it is three to six words with two longer words. Without that last floor, cyron's own field matched his dictation on "it is still a". Neon reviews main before the release.

## 0.13.0 release review

Neon's release review (v0.12.1 → main 169b76bd, 74/100) found three Mediums in this guard. Each is reproduced by `testEchoGuardHoldsOnReleaseReviewCases`, which failed on main and is fixed in #335:

- Three to six words of a copy counted as said when two of their longer words were anywhere in the transcript, in any order. "They said we should also book the hotel." kept a copied "…should ask if they have a plan…". `saidInOrder` now needs those words in one sentence, in order and close together.
- A copy shorter than four words was never checked with `said`, so "Send invoice." written "Send the invoice." and "fifty dollars" written "$50" were dropped. `saidAgain` now checks `said` from two words, and `spoken` skips hesitations.
- After a line break, a bullet that opens the dictation ("- Passport") was dropped. After "…Friday\n- " the line break went unseen, and the writer's joining period stayed. Only closing and sentence marks go now, and a line break anywhere after the field's last word counts.

Neon's review of #335 on 83d0a393 scored 68 and found seven issues. Four were Medium: `said` itself still matched two or three longer words in any order; `spoken` lost the check that a number said after a hesitation stands alone ("Um, one more thing." kept "[1]"); a two-word numbered echo ("Option 1:") counted as said; and an attached "%" was left after a line break, which 0a30bbdd fixes. Three were Low: `saidInOrder`'s window counted short words; hesitations counted against the sentence-opening reach; and dropping the tail check lost a sentence end said with its number in words ("it costs fifty dollars"). `said` is now split into `withoutDigits`, `saidInOrder` and `opensASentence`. Each case has a test.

Known limits, accepted on #335. A short line with a number ("Pay $50.", "10:30.", "Take 5mg.", "5th Avenue.") counts as said when its other words are said with any number in the number's place, and the number's value isn't compared. So "Pay two thousand dollars" keeps a copied "Pay $1000.", and "Take five micrograms" keeps "Take 5mg.". Four Neon rounds (78, 68, 72, 68) and about 60 bot findings showed that speech reads numbers too many ways ("nine eleven", "half a million", "May twenty first", "ten zero five", "five millilitres") for value matching to stop dropping spoken lines, so on 2026-12-08 the Space chose to keep a repeated line rather than risk losing one. A label with two words and a number ("Meeting room 101:") stays twice when the dictation says some other number. A line with two or more other words that the speaker said stays however its number was heard. In a transcript that NLLanguageRecognizer clearly calls another language, any word counts as the number. A two-word line said in another order mid-dictation isn't kept, because two words in any order match by chance. A period after an abbreviation, initial or dotted acronym ends a sentence before a capital, because "Plan A. Five minutes." and "10:30 a.m. Pay…" are two sentences. A spoken line with "J. Smith" or "U.S. Embassy" in it can therefore be read as two fragments and lost.
