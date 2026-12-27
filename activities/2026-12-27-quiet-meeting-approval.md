# Quiet meeting speech and key guidance, 2026-12-27

The second 0.29.0 release review found a possible reason for a missing first sentence. On the Mac mini, the tests-only revision 73f1f71a selected 3.6–10 s instead of 0–10 s when four seconds at −32 dBFS preceded six at −20. A 1.2 s quiet gap and equal-level broadband noise were controls. The original meeting's cause remains unknown.

Use pitch evidence to relax the level gate only for likely voiced windows. Keep the original call detection thresholds. Separate cached words for requests that recover quiet speech because old window numbers can now refer to different times. Reverting restores the earlier gate and cache lookup without deleting any recordings.

Both injected writer key checks failed on the baseline. Eight extracted UI cases also failed: Mac setup contradicted itself on offline saves and hid the successful offline notice, and iPhone History exposed approval and auth codes. Setup now separates storage, approval and verification. History directs people to the selected provider. No change to upload permission.
