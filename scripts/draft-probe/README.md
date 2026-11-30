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
  `probe/done`. The op list is in the file's doc comment. While it plays a
  dictation, drafts go into every host (`DraftProbe.draftsEverywhere`), not
  only `Delivery.draftHosts`.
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

`iOS/Keyboard/Sources/DraftSwapPrototype.swift` holds two candidate swaps the
probe drives in-process (ops `pBegin`, `pSwap`, `pReset`): P types the
transcript with `insertText`, H as marked text and sends `unmarkText` alone in
a turn before swapping. Both trust only the document state the host pushes
after a sync, and stop (logged as `proto stop` with the rule) on any mismatch.
The sync is `nudge` by default: the cursor one character back in one turn and
forward in the next, which makes the host push twice; `adjustTextPosition(0)`
and the `requiresInputManagerSync` flag push nothing when the host's text has
not changed.

The zoo and the page take scripted edits from the host's side (`Host.act`):
`reset` (text and cursor), `caretStart`, `clear`, `append`, and `rewrite` for
page fields. The zoo reads them from `Documents/act.json`; the page polls the
server's `/act` queue.

- SYNC: with nothing marked, `insertText("abc")`, or `setMarkedText` then
  `unmarkText`, and a sync by each method; then the host's own edits and a
  real tap, with the pushes that arrived unprompted and each sync after them.
  Each sync row says whether the pushed text equals the field, and whether
  the field changed.
- S, P, H: whole dictations, by today's swap (S, the keyboard's own draft
  code) or a prototype, from `Hi |`, `Hi |there` and an empty field. Each row
  is `swapped`, `kept`, `spacing only` or `FAIL` (with its kind), judged on
  the exact final text, with the rules that stopped a prototype, the time
  from the swap to the final text, and the syncs' latency.

```sh
scripts/draft-probe/probe.py suite zoo:textView SYNC P H S
```

If taps stop reaching the device (no tap moves the cursor), reboot it with
`xcrun simctl shutdown` and `boot`; it happened after reinstalling the app
over a running keyboard.
