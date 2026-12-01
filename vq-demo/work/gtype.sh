#!/bin/bash
# Runs inside Ghostty: type the text in $W/gtype.txt into the frontmost app
# (TextEdit), after making TextEdit frontmost again.
W=/Users/lobster/Documents/bbe/vq-demo/work
T=$(cat "$W/gtype.txt")
osascript - "$T" <<'EOF' > "$W/gtype.out" 2>&1
on run argv
  tell application "System Events"
    set frontmost of process "TextEdit" to true
    delay 0.2
    repeat with c in characters of (item 1 of argv)
      keystroke c
      delay 0.09
    end repeat
  end tell
  return "ok"
end run
EOF
