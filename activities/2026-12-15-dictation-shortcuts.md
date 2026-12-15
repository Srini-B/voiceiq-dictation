# Multiple Mac dictation shortcuts

Cyron wanted to use Right Option without replacing the MacBook mic key. One event tap feeds all shortcuts into the same session so either key can stop the other. The tap reports which presses came from modifiers because only those need the accidental-chord delay when the microphone is unavailable.

`SettingsStore` reads the earlier single value or `hotkeyKey` as a one-item list. Edits save the ordered list under the same local preference and send one change notification. Older builds cannot read the array. On downgrade, select the first key again in Settings.

`MicrophoneKeyTests` covers mixed starts and stops, held modifiers, conflicts and capture. `SettingsLiveUpdateTests` covers the first-key hint, conversion, removal and notification.

On the Mac mini, the saved-list hint test returned Fn instead of the mic key on `9c8985ba`. All 18 targeted tests passed on `17c049c1`, as did CI. Neon scored that head 84/100. Meeting could take Paste’s shortcut. The fix checks recording and reset together. It also gives each recording its own ID, handles the mic key without the tap and identifies rows by shortcut instead of position. Pass 1 used 182,107 input and 52,633 output tokens. Weekly quota fell from 10% to 9%, five-hour quota from 58% to 53%.
