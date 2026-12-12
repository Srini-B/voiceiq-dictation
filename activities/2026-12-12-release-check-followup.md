# 2026-12-12: Follow-up to the 0.14.0 release check

## English take-backs

The streamed draft and the final insertion used different marks before "not". The English tidy path preserved either mark. It now uses a comma when the speaker repeats the cut-off word after "not" and follows it with a comma. The punctuation alone doesn't tell us which words to delete. Quotes and **As spoken** keep the original text.

On the Mac mini, `TidyTests.testTakeBackAfterACutOffWord` failed three assertions on 83cca394. The Tuesday example kept the attached hyphen or em dash, and the Sam example kept the hyphen. Run `swift test --package-path VoiceIQCore --filter TidyTests.testTakeBackAfterACutOffWord` to repeat the check.
