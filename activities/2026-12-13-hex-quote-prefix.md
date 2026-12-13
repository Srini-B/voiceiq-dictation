# Keyboard follow-up for 0.16.0

Neon scored the deferred keyboard review 82. Both findings came from #359.
Patch `0027` now uses the same rule to insert a spaced quote and to count it
later. Closing punctuation, whitespace and the end of the field close the
quote. Patch `0009` checks near-misses against the same unfinished-prefix
rule as spelling guesses and other spatial readings.

On the Mac mini, both regression tests failed on `d5462a45`. Six assertions
showed the wrong quote direction or depth. The seventh showed `hel`, `help`,
`gel` instead of `hel`, `help`, `hello`. Replaying all 26 patches on Hex
`49feaee9` reproduced the fixed source without a diff.

Neon scored #383 at `53c48e0a` 82. The prefix fix passed, but the tap
still saw raw curly quotes where the scan saw straight ones. The scan also
treated a newline or opening bracket like a typed space. Patch `0027` now
normalizes the next character and checks for a closing boundary only after
a literal space.
