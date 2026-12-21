# 21 December 2026: Granola CSV line breaks

Neon's deferred review of #442 found two cases where line breaks changed the
meaning of a field. Swift treats CRLF as one character, so testing a single
CR or LF against a string containing CRLF missed both. The exporter now checks
the first Unicode scalar. The importer splits Markdown blocks only before a
heading, keeping tab-indented lines under Summary.

On the Mac mini, both new tests failed before the fix at `d2ede5bf`. The CSV
omitted the apostrophe before lone CR and LF, while CRLF passed. Re-import
replaced the summary with “Imported from VoiceiQ.” and moved summary text into
decisions. Run `swift test --package-path VoiceIQCore --filter GranolaImportTests`
to check both cases and the surrounding import behavior.

Neon's first pass on #449 found another boundary before Decisions. The same
test on the original `c58f20e8` parser and the first patch returned `Note`
instead of `Note\r`. Matching the separator as Unicode scalars lets its first
LF start a block even when the preceding summary ends with CR. The title
test also uses one timestamp so crossing midnight cannot create a second folder.
