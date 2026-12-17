# 17 December 2026: iPhone keyboard fallback

The 10–16 December export has 21 keyboard launch lines across several builds.
The 06:25 and 07:03 entries on 16 December both ran build 110. Only the
07:30 entry ran 111. Each launch line shares a timestamp with a host lookup
because `DebugLog` adds it on the first write. The log gives neither the time
to show the keys nor the reason a process ended.

VoiceiQ requested the supplementary lexicon before creating the hosting view.
It also started Smart context while the text checker was still queued, so the
model could check its memory budget before spelling allocated memory. The
keyboard now uses Hex's existing delays after appearance: 300 ms for spelling
and at least 600 ms for the model. A slow lexicon reply can still arrive later.
VoiceiQ's own Dictionary stays available immediately. iOS text replacements
can be unavailable during the initial delay.

Dismissal and memory warnings cancel pending warmups. Dismissal also calls
Hex's teardown for temporary panels, observers and touches. The opt-in
[debug log](../docs/DEBUG_LOG.md#when-ios-shows-its-own-keyboard) records
the stages without field contents. `KeyboardLaunchTests` checks the request
across an immediate dismissal and two longer appearances. The simulator
memory check cannot establish the cause on the reporting phone.
