# Hex keyboard sync, 12 December 2026

Synced `0866310d` to `49feaee9` with all 26 patches. The English resources
did not change. VoiceiQ still omits `en.hxkg`, so the tests use the stock
swipe spreads and omit Hex's check for that file.

Rebased `0009` around the new correction checks. Kept the empty-field retype
fix and the repeated-key tie in `0014`. Hex now visits the end of a loop on
the next iteration. In `0018` the start keeps its own departure until `push`
merges coincident points. The old seven-eighths arc no longer qualifies as
a loop, so the test uses a 348° arc and checks both separate and merged ends.
`0024` still requires both timestamp arrays. Space and learning retain
`0016` and `0025` unchanged.

Field Zoo confirmed `0027` kept the space before a new quote after a swipe.
A direct quote tap after `She said "hello ` still produced an opening mark.
Extended `0027` to close the open quote when the cursor is before whitespace
or at the end, keeping the typed space. Before another word it can still open
a nested quote.

The first test run exposed two differences from Hex's test host. Patch `0001`
now finds `never-suggest.tsv` in the embedded keyboard, like `en.hextm`.
The apostrophe test seeds an in-memory journal because space reloads learning
from the journal after each word.

The PR review found that Hex's offline replay scorecard overwrites the left
space bar's centre with the right one on split keyboards. VoiceiQ has no
caller for this analysis tool, so the manifest excludes it. The keyboard's
touch handling and adaptive learning do not use the scorecard.

`bash scripts/sync-hex-keyboard.sh --check` reported `49feaee907cb` current.
Running the pinned sync again produced no diff against the staged keyboard.
