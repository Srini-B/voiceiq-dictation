# Beacon stayed expanded after a quick exit

On signed build 103 at `46947f03`, the meeting controls sometimes stayed open after the pointer left the capsule but remained in the transparent panel. Quick dictation release and Stop did not leave recording controls behind.

With Finder in front, click the mic at (966, 948). About 60 ms after mouse-up, move the pointer in one event to (815, 910). The panel starts at (660, 878) and measures 600 × 96 pt. At 700 ms and again at 2 seconds, the controls were still visible on three of five unmutes and one of five mutes. Moving to (600, 800) collapsed all four.

SwiftUI can miss the exit when the pointer jumps into the transparent margin. The meeting pill now checks mouse moves inside the panel and closes if the pointer is outside the expanded capsule. SwiftUI still handles entry and all other pill states. Drag events, snap and relocation keep their existing behavior.

Repeat the same moves and check for the 32 pt ring after each exit. Keep the pointer on the mic as a control: the buttons should stay available. Interrupt a grip drag with a ring change and compare the next hover with main.

The 0.17.0 review found a gap before the controls accept clicks. At 120 ms, Beacon checks that the pointer is still inside the compact pill before growing. At 420 ms it checks the displayed capsule through Core Animation's presentation layer, so moving onto a visible Stop button during expansion keeps the controls open. On collapse, one check restarts normal hover if the pointer is already over the compact pill. A later return still depends on SwiftUI reporting entry.

On `717df783`, panel moves also opened the pill. Neon scored that version 78/100 because it could expand over a pointer that left during the first 120 ms or miss a later exit beyond the panel. We removed that entry path. Weekly quota stayed at 32%, five-hour quota went from 81% to 79%. Usage: 48,676 input tokens and 29,583 output, 78,259 total.

Neon scored `7bd43a6c` 78/100. It flagged stale coordinates after panel moves and a missed hover after ring changes (both Medium), plus unnecessary view updates on pointer movement (Low). Telemetry and credits were off. Weekly quota went from 37% to 36%, five-hour quota from 100% to 96%. Usage: 103,430 input tokens, 49,038 output, 46,825 thinking, 183,925 cache reads, 152,468 total.

Neon scored `58c97b1a` 82/100. The signed retest passed 12 rapid exits, but review found that a cancelled drag could block hover (Medium) and snapping could use stale geometry (Low). We dropped the general hover replacement. Weekly quota went from 35% to 34%, five-hour quota from 93% to 90%. Usage: 54,258 input tokens and 42,192 output, 96,450 total.
