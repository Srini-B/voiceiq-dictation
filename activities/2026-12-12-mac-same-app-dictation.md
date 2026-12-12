# Mac dictation follows the cursor in the starting app

The insertion check treated a different Accessibility element as an app switch. Cyron wants to move between fields and visit other apps before the result arrives. A matching process ID now lets the first finished insert follow the cursor. Drafts stay tied to their own field so a rewrite cannot overwrite a second field. Returning after the ⌘V prompt does not trigger a paste because the user may already have pasted the result.

On the Mac mini, the same-app assertion failed with the old comparison and passed with the fix. The package suite passed 658 tests with no failures. One keyboard layout test skipped because the Mac used ABC-India. The signed app still needs the switch-and-return check in [product reliability](../docs/design/product-reliability.md) and a check that moving after a draft appears leaves the second field untouched.
