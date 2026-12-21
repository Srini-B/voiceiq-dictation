# Mac transcript word fixes, 17 December 2026

The [Transcripted interaction](https://github.com/r3dbars/transcripted/commit/100ce18b) inspired the Mac popover. VoiceiQ keeps its own segment IDs and maps the clicked character to the spoken text, so search highlights and repeated words do not shift the edit. Save and Undo check the stored line against the version the user saw. Other meetings contribute to the count only.

`MeetingTranscriptEditTests` covers repeated words and lines, stale saves and undo, suggestions and whole-word counts. The existing Dictionary store handles new variants and duplicate pairs.

## 21 December 2026

Neon's deferred review of #439 found that switching words could carry over an unfinished correction. The Mac popover now uses the segment ID and word range together so each occurrence gets its own draft, checkbox and meeting count. The regression uses two identical lines with the same name twice in each.
