#!/bin/bash
# Runs inside Ghostty (it has Accessibility). Opens a fresh TextEdit document,
# raises that window by name, hides the other apps (Ghostty too), places the
# window, enlarges its font, then types $W/gtype.req whenever it appears,
# always into that window. Stops on $W/gstop.
W=/Users/lobster/Documents/bbe/vq-demo/work
NAME=$(cat "$W/gdoc.name")
DOC="$W/$NAME.txt"
printf '' > "$DOC"
rm -f "$W/gstop" "$W/gtype.req"
open -a TextEdit "$DOC"
sleep 2.5
osascript - "$NAME.txt" <<'EOF' > "$W/gprep.out" 2>&1
on run argv
  set docName to item 1 of argv
  tell application "System Events"
    tell process "TextEdit"
      set frontmost to true
      set w to (first window whose name starts with docName)
      perform action "AXRaise" of w
      delay 0.5
      keystroke "h" using {command down, option down}
      delay 0.8
      set position of w to {380, 600}
      set size of w to {1160, 300}
      if name of front window does not start with docName then return "front is " & (name of front window)
      repeat 9 times
        click menu item "Bigger" of menu 1 of menu item "Font" of menu 1 of menu bar item "Format" of menu bar 1
        delay 0.15
      end repeat
    end tell
  end tell
  return "ok"
end run
EOF
while [ ! -e "$W/gstop" ]; do
  if [ -e "$W/gtype.req" ]; then
    T=$(cat "$W/gtype.req"); rm -f "$W/gtype.req"
    osascript - "$T" "$NAME.txt" <<'EOF' >> "$W/gtype.out" 2>&1
on run argv
  tell application "System Events"
    tell process "TextEdit"
      if name of front window does not start with (item 2 of argv) then return "refused: front is " & (name of front window)
    end tell
    repeat with c in characters of (item 1 of argv)
      keystroke c
      delay 0.09
    end repeat
  end tell
  return "typed"
end run
EOF
  fi
  sleep 0.1
done
