# iPhone Dictionary CSV import reads coordinated, 7 Dec 2026

Follow-up from the 7 Dec upstream watch (`2026-12-07-upstream-watch.md`). cyron asked for it the same day.

## Why

Hex `37959a415` (MIT) found that `.fileImporter` hands over a security-scoped URL in place. On a remote file provider, such as Tailscale Taildrive or an iCloud Drive file not downloaded yet, a direct read fails before the provider has fetched the file. VoiceiQ's Granola import already coordinates its reads. The iPhone Dictionary CSV import read the URL directly with `String(contentsOf:)`, so the same file showed "Couldn't read that file".

## Change

`iOS/App/Sources/Views/DictionaryView.swift` now reads the picked file inside `NSFileCoordinator.coordinate(readingItemAt:options: .withoutChanges)`. The read runs on a global dispatch queue, bridged back with a checked continuation, so the main actor isn't blocked while the provider downloads the file. The security-scoped access is held across the coordinated read. The result, and the "Imported N words" or "Couldn't read that file" message, comes back on the main actor as before.

The Mac's Dictionary import is unchanged. On macOS, a direct read of a file-provider item fetches the item first.

## Checks

No test was added: the change is app-target glue around a system read, and VoiceIQCore's `DictionaryStore.importCSV` is unchanged and already tested. The iPhone app builds on the Mac mini, and CI runs the iOS build.
