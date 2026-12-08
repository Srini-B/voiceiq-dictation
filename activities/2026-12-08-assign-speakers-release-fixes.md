# Assign speakers: 0.13.0 Mac release-check fixes (F2, F4, F5)

The Mac release check of 50323dbc found three meeting-names issues. This PR fixes all three.

- F2 (Medium): in Assign speakers, Play used the mic for far-side speakers whenever the owner never spoke. On a listen-only call that played the owner's mic instead of the person. Play now picks each far-side speaker's track by sound: the system track when it has sound in most of their timed lines, otherwise the mic. The first version followed `CallAudio.isOnline` instead. The signed-build check showed that still played the mic on a short Meet call heard on headphones: the mic was silent with no echo, and only 3.0 s of 25.5 s of far-side sound counted as far side, under the 5 s a detected call needs. That is also how F3 happens. The view reads the tracks once, off the main thread.
- F4 (Low): "Uninstall" from a Chrome web app's menu was recorded as a seen name. Chrome web-app window and menu words ("Uninstall", "App info", "Open in Chrome", "Copy URL", "Print", "Cast", "Translate", and others) are now UI words.
- F5 (Low): at the default window width, the suggested name's reason was cut to two lines. It now shows in full on its own lines, above Other name… and Confirm.

F3 is left as a known gap: a hand-started recording with far-side sound and a silent mic was counted as a room, and the cause isn't clear from that rig alone.
