# Beacon stayed expanded after a quick exit

On signed build 103 at `46947f03`, the meeting controls sometimes stayed open after the pointer left the capsule but remained in the transparent panel. Quick dictation release and Stop did not leave recording controls behind.

With Finder in front, click the mic at (966, 948). About 60 ms after mouse-up, move the pointer in one event to (815, 910). The panel starts at (660, 878) and measures 600 × 96 pt. At 700 ms and again at 2 seconds, the controls were still visible on three of five unmutes and one of five mutes. Moving to (600, 800) collapsed all four.

The capsule relied on a hover exit from the view that changed under the pointer. The fixed panel now tracks the pointer against the capsule's current frame. Repeat the same moves and check for the 32 pt ring after each exit. Keep the pointer on the mic as a control: the buttons should stay available.
