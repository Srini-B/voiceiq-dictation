# 2026-12-13: Screen evidence at the end of a clause

Neon's 0.14.0 review found that the name rules discarded a spelling note even when the screen confirmed it. The fallback runs only after those rules reject the note. This keeps an already recognized note such as “Book the Web center, web with two Bs.” with the writer.

On the Mac mini, `ValidationGateTests.testScreenConfirmsOtherwiseMissedClauseEndSpelling` at `ffc6526d` left “Web with two Bs.” and “web with two Bs, please.” unchanged. Both assertions failed. The empty screen, “Web”, “Webbing” and grade controls passed.

All 31 ValidationGateTests passed at `15b14d5b`. Neon scored PR #385 at 82/100. The fallback could apply only the first of two comma-separated notes (Medium) or change “Then” to “The” and “Now” to “No” (Low). All five new assertions failed on that head on the Mac mini. The fallback now excludes openers and checks for an adjacent note across commas as well as spaces. The original rules still decide which notes combine without screen evidence.

Review usage (`voiceiq-c54f-385.json`): 111,782 tokens (77,254 input, 34,528 output including 32,456 thinking), 182,341 cache reads. Weekly quota went from 88% to 87% and five-hour quota from 50% to 48%.
