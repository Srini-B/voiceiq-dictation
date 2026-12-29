# 29 December 2026: Dictionary clock rollback

With a synthetic entry dated 100 seconds ahead of the simulated save time,
the old save path let a stale snapshot restore both a removed star and a
deleted word in either merge order. The isolated Swift replay used a private
defaults suite and no iCloud or device clock changes.

Local saves now advance only the changed ID past its last known edit or
deletion. This keeps one fast device's timestamp from spreading to unrelated
words. The snapshot format and 180-day deletion policy stay unchanged.

Both orders passed after the fix. In a standalone Linux Swift run of the two
new snapshot tests, replacing the timestamp calculation with wall time failed
seven rollback assertions; the ordinary two-device merge passed either way.
See the PR for Apple builds and package tests. Reverting needs no migration
but leaves subsequent changes vulnerable to clock rollback again.

The Mac mini passed both tests on 86b8178d. Neon scored that revision 95
with two Lows (40,240 input, 28,902 output, 116,150 cache reads; weekly
75% → 74%, five-hour 97% → 96%). The revised test round-trips deletions
and restorations too. A maximum finite timestamp reproduced an infinity
encoding error before the guard. At that limit only, the timestamp stays
tied so the dictionary can still be saved and deletion wins.
