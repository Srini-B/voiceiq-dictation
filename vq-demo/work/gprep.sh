#!/bin/bash
# Runs inside Ghostty (it has Accessibility): bring an empty TextEdit document
# to the front, hide every other app, size the window, enlarge the font.
W=/Users/lobster/Documents/bbe/vq-demo/work
printf '' > "$W/te.txt"
open -a TextEdit "$W/te.txt"
sleep 2
osascript <<'EOF' > "$W/gprep.out" 2>&1
tell application "System Events"
  set frontmost of process "TextEdit" to true
  delay 0.5
  keystroke "h" using {command down, option down}
  delay 0.8
  tell process "TextEdit"
    set position of window 1 to {360, 140}
    set size of window 1 to {1200, 520}
  end tell
  repeat 6 times
    keystroke "+" using {command down}
    delay 0.15
  end repeat
end tell
return "ok"
EOF
