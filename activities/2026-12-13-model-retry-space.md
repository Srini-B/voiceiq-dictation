# Model download retry space, 2026-12-13

Neon's review of #358 found that a Mac write error reported only the model
size. The next download also needed room for recording. Both paths now use
the same calculation, including other downloads still in progress.

On the Mac mini, the pre-fix test failed all six comparisons. POSIX, Cocoa,
and URL errors each understated Nano by 1 GiB and the full model by 2 GiB.
The test injects errors without downloading models or filling the disk.
