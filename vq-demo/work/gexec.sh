#!/bin/bash
# Runs inside Ghostty (Accessibility). Whenever $W/gcmd.applescript appears,
# runs it and writes its result to $W/gcmd.out. Hides Ghostty first so it
# never covers the screen. Stops when $W/gexec.stop exists.
W=/Users/lobster/Documents/bbe/vq-demo/work
rm -f "$W/gexec.stop"
osascript -e 'tell application "System Events" to set visible of process "Ghostty" to false' >/dev/null 2>&1
echo ready > "$W/gexec.ready"
while [ ! -e "$W/gexec.stop" ]; do
  if [ -e "$W/gcmd.applescript" ]; then
    mv "$W/gcmd.applescript" "$W/gcmd.running"
    osascript "$W/gcmd.running" > "$W/gcmd.tmp" 2>&1
    mv "$W/gcmd.tmp" "$W/gcmd.out"
  fi
  sleep 0.1
done
