# Multiple Mac dictation shortcuts

Cyron wanted to use Right Option without replacing the MacBook mic key. One event tap feeds all shortcuts into the same session so either key can stop the other. The tap reports which presses came from modifiers because only those need the accidental-chord delay when the microphone is unavailable.

`SettingsStore` reads the earlier single value or `hotkeyKey` as a one-item list. Edits save the ordered list under the same local preference and send one change notification. Older builds cannot read the array. On downgrade, select the first key again in Settings.

`MicrophoneKeyTests` covers mixed starts and stops, held modifiers, conflicts and capture. `SettingsLiveUpdateTests` covers the first-key hint, conversion, removal and notification.
