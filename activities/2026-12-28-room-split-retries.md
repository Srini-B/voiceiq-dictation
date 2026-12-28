# Reuse paid room and split requests

The 0.29.1 release review caught a cache miss on unchanged 0.29.0 recordings. The Mac mini reproduced it on main: both keyless providers reached their approval check for a quiet room with saved words. A steady hum also reached the provider check instead of the replacement warning. No paid requests ran.

Compare each padded request with the shipped detector’s cuts. Reuse compatible windows even when the other track changed. Check both tracks for replacements before making any request and keep the meeting’s provider-specific approval through interruptions. The mixed-call comparison stays unchanged.

Run `MeetingTracksTests.testShippedRoomAndSplitWindowsRequireApprovalOnlyForChangedCuts` on the Mac mini for unchanged speech, hum and DC bias through recovery and speaker repair. If the check fails, hold 0.29.1. The old cache files remain intact.
