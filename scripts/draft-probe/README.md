# Draft probe

Measures what the VoiceiQ keyboard can know about the field it types in, and
replays the draft swap (`KeyboardDraft`) in many kinds of field. It runs in the
iOS Simulator only.

## Parts

- `iOS/Keyboard/Sources/DraftProbe.swift` and `DraftProbeRuntime.{h,m}`: a
  probe inside the keyboard, compiled only under
  `DEBUG && targetEnvironment(simulator)`. It reads commands from
  `probe/cmd.json` in the App Group container (`group.io.blue.voiceiq`),
  appends what it saw to `probe/log.jsonl`, and writes the command's id to
  `probe/done`. The op list is in the file's doc comment. It also logs each
  draft check the keyboard runs (`event: check`, with its outcome, duration
  and writes) and each draft it declines (`event: declined`).
- `zoo/`: the field zoo, a host app built with `swiftc` (no Xcode target). It
  shows one field per launch and logs the field's text, marked range and
  selection to `Documents/zoo.jsonl` on every change.
- `web/`: `fields.html` (textarea, input, contenteditable, a textarea whose
  script sets its own value, an upper-casing input, Quill) and `server.py`,
  which serves it and collects what it logs.
- `probe.py`: sets up a Simulator and runs the scenario groups.

## Run

```sh
scripts/mac-queue.sh wait <thread> other "draft probe"
xcodegen generate && git checkout -- App/Info.plist iOS/App/Info.plist
xcodebuild build -project VoiceIQ.xcodeproj -scheme VoiceIQiOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/probe -quiet
scripts/draft-probe/probe.py setup            # prints the new device's UDID
scripts/draft-probe/probe.py suite zoo:textField A E F G
scripts/draft-probe/probe.py suite zooweb:controlled A G
scripts/draft-probe/probe.py teardown
scripts/mac-queue.sh done <thread>
```

`setup` enables the VoiceiQ keyboard without the Settings UI and makes it the
keyboard every field opens with: `AppleKeyboards` in the global domain,
`KeyboardsCurrentAndNext`, `KeyboardLastUsed` and
`KeyboardLastUsedForLanguage` in `com.apple.keyboard.preferences`, Full Access
as a `kTCCServiceKeyboardNetwork` row in the device's `TCC.db`, then a reboot.
Taps use `axe touch --down --up`: `axe tap` and `axe type` do not reach an
iOS 27 Simulator device here.

Hosts: `zoo:<kind>` with kind `textField`, `textView`, `swiftUITextField`,
`swiftUITextEditor`, `secure`, `search`, `controlled` (assigns its own text on
`editingChanged`), `reformatting` (a delegate rewrites the text in
`textViewDidChange`), `refusing` (`shouldChangeCharactersIn` returns false);
`zooweb:<page field>` for the page in the zoo's `WKWebView`; `safari:<page
field>` for the page in Safari. Page fields: `textarea`, `input`,
`contenteditable`, `controlled`, `uppercase`, `quill`.

`app:<bundle>:<label>...` launches a system app and taps each accessibility
label in turn to reach a field; the probe types the starting text. Its ground
truth is the field's accessibility value, read only at the end (no history,
no marked range).

`rn:exp://127.0.0.1:<port>` is a controlled React Native `TextInput`
(`rn/App.js`) in Expo Go's Simulator build. Put `App.js` in a blank Expo
project (`npx create-expo-app --template blank`), run
`npx expo start --port <port> --offline`, install Expo Go's Simulator build
(its `iosClientUrl` from `https://exp.host/--/api/v2/versions/latest`), and
set `DRAFT_PROBE_STARTS=end`: the input always starts as `Hi `.

Environment:

- `DRAFT_PROBE_PATHS=a,b.c`: key paths read on the proxy (private state) in
  every sample and callback.
- `DRAFT_PROBE_PERFORM=sel1,sel2`: selectors group E sends to the proxy.
- `DRAFT_PROBE_F=abc,family` and `DRAFT_PROBE_G=<scenario names>`: limit
  groups F and G.
- `DRAFT_PROBE_TRIALS=<labels>` limits group SYNC; `DRAFT_PROBE_SCENARIOS=a|b`
  (separated by `|`) limits groups S, P and H.
- `DRAFT_PROBE_RESET_SYNC=nudge|adjust|flag|none`: the sync sent after each
  field reset (default `nudge`), so the keyboard's copy starts fresh.
- `probe.py dump <host>` prints the proxy's class, methods and ivars, plain
  and with `abc` marked. `probe.py raw <host> cmd.json` runs one command.

## Groups

- A: `setMarkedText("abc")` alone in a turn, sampled at 0, 100, 500 and
  1500 ms, with each callback, from `Hi |` and `Hi |there`; then C,
  `insertText("XYZ")` in a later turn, against the expected text.
- E: `adjustTextPosition(0)` and each `DRAFT_PROBE_PERFORM` selector while
  `abc` is marked.
- F: a draft made plain with `unmarkText`, then one Delete per grapheme, code
  point or UTF-16 unit and `insertText("W")`, in one turn and over two.
- G: whole dictations through the keyboard's draft code: earlier text then a
  dictation; dictation, typed ` Noted`, dictation; two back to back; a key and
  Delete while the draft is marked; a 300-character draft; Tamil with an
  emoji.

Each row is the field's ground truth (`text marked=[location, length]
sel=[location, length]`; page fields show `marked=composing` between
`compositionstart` and `compositionend`) next to the proxy's readings.

## Round 2: swap prototypes (`swap.py`)

The two prototype swaps (`DraftSwapPrototype.swift`, groups SYNC, S, P, H)
were rejected and removed on 2026-12-01; `swap.py` and `round3.py` to
`round7.py` are kept as the record of rounds 2 to 7 (`activities/2026-12-01-*`).
Groups that used the prototype ops no longer run.

## Round 8: confirming the copy (`round8.py`)

Can the keyboard confirm its copy of the field before it types a draft? A
nudge (one move, then the move back, each alone in a run-loop turn), with
every report the host sends after each move and the field's own caret, next
to the field's ground truth. Kept as the record of the 2026-12-03 run
(PR #242, the stale-caret finding).

```sh
DRAFT_PROBE_RESET_SYNC=none DRAFT_ROUND8_OUT=r8.jsonl scripts/draft-probe/round8.py nudge zooweb:textarea middle 8
scripts/draft-probe/round8.py nudge zoo:textView start 5 +-        # +1 first
scripts/draft-probe/round8.py nudge safari:textarea empty 5 -+ 2000 # 2 s per move
DRAFT_PROBE_RESET_SYNC=none scripts/draft-probe/round8.py script zooweb:textarea reset 5
scripts/draft-probe/round8.py summary r8.jsonl
```

Cases: `end` and `middle` (`Hi there`, caret 8 or 3), `start` (caret 0),
`empty`. `script` opens `Hi there|` at 3, confirms it with a nudge, then has
the page or zoo app edit the field (`reset` to `Ok yes there` at 2,
`rewrite`, `caretStart`) before measuring. `summary` rescores stored rows.

## Drafts everywhere (`everywhere.py`)

Whole dictations through the shipped draft, swap, check and place memory,
one row per host and case, judged on the field's own text:

```sh
scripts/draft-probe/everywhere.py zoo:textView safari:controlled
scripts/draft-probe/everywhere.py --cases empty,middle zoo:refusing
```

Cases: `empty`, `end`, `middle`, `twice` (two dictations back to back),
`key` (the letter `k` typed while the draft is up), `long` (a 599-character
draft of numbered words that never repeats), `emoji` and `emoji-middle` (a
written text ending in an emoji, at the end and mid-text), `kept` (no
written text comes, then `k`), `learned` (a third input session after a
dictation in each of two earlier ones), `dismiss` (the keyboard dismissed
while the draft is up). `--places` runs the place memory across input
sessions in two orders (failures first, a clean swap first).

The expected text is computed from the inputs only: each piece is fitted
where the cursor is by the keyboard's own `SurroundingText` (`fit.swift`,
built with `swiftc` on first use) and compared exactly, with the cursor
position. Rows print texts in backticks with trailing spaces as `·`. A
page field's text is one report the page sends on request after the check
ends (`page_report`), from that page instance only: older Safari tabs keep
polling, and the per-event log can arrive out of order. A refusing zoo
field must end as it started. Each row also has the drafts the keyboard
marked, the notices it showed, and each check's outcome, duration and
trace. `DRAFT_EVERYWHERE_OUT=<file>` also writes the rows as JSON lines;
`DRAFT_PAGE_LOG=off` turns off the page's per-event log.

`realpath.py HOST [RUNS]` runs whole dictations through the app instead
of the probe's stand-in: the keyboard's mic key, the app's coordinator with
a simulated transcript (`VOICEIQ_SIMULATED_TRANSCRIPT`, Debug Simulator
builds only, no API key), the app's draft offer and delivery, and the
keyboard's swap and check. `realpath.py zoo:refusing 3` shows the third
dictation's draft declined in a learned place; the app's session log then
reads "draft declined by the keyboard after N ms".

If taps stop reaching the device (no tap moves the cursor), reboot it with
`xcrun simctl shutdown` and `boot`; it happened after reinstalling the app
over a running keyboard.
