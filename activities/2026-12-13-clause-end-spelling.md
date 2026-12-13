# 2026-12-13: Screen evidence at the end of a clause

Neon's 0.14.0 review found that the name rules discarded a spelling note even when the screen confirmed it. The fallback runs only after those rules reject the note. This keeps an already recognized note such as “Book the Web center, web with two Bs.” with the writer.

On the Mac mini, `ValidationGateTests.testScreenConfirmsOtherwiseMissedClauseEndSpelling` at `ffc6526d` left “Web with two Bs.” and “web with two Bs, please.” unchanged. Both assertions failed. The empty screen, “Web”, “Webbing” and grade controls passed.
