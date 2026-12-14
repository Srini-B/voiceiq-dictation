# Beacon stayed expanded after a quick exit

On signed build 103 at `46947f03`, the meeting controls sometimes stayed open after the pointer left the capsule but remained in the transparent panel. Quick dictation release and Stop did not leave recording controls behind.

With Finder in front, click the mic at (966, 948). About 60 ms after mouse-up, move the pointer in one event to (815, 910). The panel starts at (660, 878) and measures 600 × 96 pt. At 700 ms and again at 2 seconds, the controls were still visible on three of five unmutes and one of five mutes. Moving to (600, 800) collapsed all four.

The capsule relied on a hover exit from the view that changed under the pointer. The controller now checks the screen pointer against the current capsule on local and global mouse events, after panel moves and on show. It clears hover on hide. Only crossing the boundary changes the model. A new ring restarts the hover delay even when the pointer stays still.

Repeat the same moves and check for the 32 pt ring after each exit. Keep the pointer on the mic as a control: the buttons should stay available. Drag the grip far enough that the pill snaps away from the pointer and check that it closes without another move.

Neon scored `7bd43a6c` 78/100. It flagged stale coordinates after panel moves and a missed hover after ring changes (both Medium), plus unnecessary view updates on pointer movement (Low). Telemetry and credits were off. Weekly quota went from 37% to 36%, five-hour quota from 100% to 96%. Usage: 103,430 input tokens, 49,038 output, 46,825 thinking, 183,925 cache reads, 152,468 total.
