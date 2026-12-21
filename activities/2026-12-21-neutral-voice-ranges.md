# Neutral voice edits, 21 December 2026

Neon flagged two cases in #436. A bridged string can change storage after the first edit. Neutral voice still works backwards so earlier UTF-16 offsets stay valid, but now converts each offset to a Swift range in the current result. The test uses an NSString with emoji, accents and three contractions.

On Swift 6.4 the original output looked correct, but a temporary check before replacement failed on 669449a9: the original indices differed from the range in the current string.

Neon scored pass one 78. The clipping exception exposed quoted words to editing. The release owner chose to keep the existing quote matcher and defer the Low. Tests cover both straight and curly quotes around the two reported sentences.
