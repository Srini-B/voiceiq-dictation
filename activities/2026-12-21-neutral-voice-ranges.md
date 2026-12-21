# Neutral voice edits, 21 December 2026

Neon flagged two cases in #436. A bridged string can change storage after the first edit. Neutral voice still works backwards so earlier UTF-16 offsets stay valid, but now converts each offset to a Swift range in the current result. The test uses an NSString with emoji, accents and three contractions.

The quote matcher still protects clearly paired quotations. Before treating a possessive or the end of the transcript as a closing quote, it now checks for decades and clipped words. The regression cases include `the '90s`, `the parents' house`, `’til` and a real quotation starting with `til`.
