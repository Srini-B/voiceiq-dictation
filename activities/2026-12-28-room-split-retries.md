# Reuse paid room and split requests

The 0.29.1 release review caught a cache miss on unchanged 0.29.0 recordings. The Mac mini reproduced it on main: both keyless providers reached their approval check for a quiet room with saved words. A steady hum also reached the provider check instead of the replacement warning. No paid requests ran.

Compare each padded request with the shipped detector’s cuts. Reuse compatible windows even when the other track changed. Check both tracks for replacements before making any request and keep the meeting’s provider-specific approval through interruptions. The mixed-call comparison stays unchanged.

On the Mac mini the same recovery and speaker repair test went from 56 failures on main to none. Four more checks reproduced missed v11 results on the first PR head. Keep each diarized track’s speaker references together after a changed cut. Run `MeetingTracksTests` for both providers, partial caches, hum, DC bias and linked speaker IDs.

If verification fails, hold 0.29.1. The old cache files remain intact. Do not resume partially processed meetings on an older build: it reads only one directory and can resend a paid window. Roll forward with the replacement guard instead.
