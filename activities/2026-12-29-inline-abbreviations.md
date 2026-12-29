# Shift after e.g. and i.e.

On an iPhone 17 simulator running iOS 27.0, the Release keyboard test on
93bf5786 typed `A` instead of `a` after `Try e.g. `, `That is, i.e. ` and
`Try (E.g. `. All sentence and manual Shift controls passed.

Apple's English (US) software keyboard typed `Try e.g. a` and `Done. A` in
a sentence-capitalizing text view. Its default autocorrection produced
`That is, I.e. a`; turning autocorrection off gave `That is, i.e. a`.
These are simulator observations, not a physical iPhone check.

Patch 0028 checks the two abbreviations before stripping closing punctuation.
This preserves sentence endings in quotes and avoids matching the end of a
longer word. Revert the patch and its synced Swift change together to roll back.
