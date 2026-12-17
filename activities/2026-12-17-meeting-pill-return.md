# Returning to the meeting pill, 17 December 2026

In #406 the pointer could return from the panel's transparent margin after the one-time collapse check. SwiftUI didn't always report another entry. The panel already reported movements to close the expanded controls, but the collapsed pill ignored those events.

The collapsed pill now uses the same movements to start or cancel its hover delay. Moving within the capsule doesn't restart the delay. The compact hit test at 120 ms and the rendered hit test at 420 ms still guard the controls.

## Signed regression check

With Finder in front and a test meeting recording, click the mic. After 60 ms, move into the transparent margin. Wait 700 ms and confirm the controls collapsed. Jump straight to the center and hold still. Check for the controls at 900 ms and 2.2 seconds. Repeat without crossing the panel edge. A pass requires the controls to reopen without a second move. Also try a crossing under 120 ms and confirm the controls stay closed.
