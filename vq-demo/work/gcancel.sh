#!/bin/bash
# Runs inside Ghostty: raise TextEdit's "Quarterly Report" window and press Esc (its sheet's Cancel).
osascript <<'EOF' > /Users/lobster/Documents/bbe/vq-demo/work/gcancel.out 2>&1
tell application "System Events"
  tell process "TextEdit"
    set frontmost to true
    perform action "AXRaise" of (first window whose name starts with "Quarterly Report")
    delay 0.5
    key code 53
  end tell
end tell
return "esc"
EOF
