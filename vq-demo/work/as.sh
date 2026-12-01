#!/bin/bash
# as.sh: run AppleScript from stdin through the Ghostty helper, print its result.
W=/tmp/vqg
rm -f "$W/gcmd.out"
cat > "$W/gcmd.new"; mv "$W/gcmd.new" "$W/gcmd.applescript"
for i in $(seq 1 ${AS_WAIT:-300}); do [ -e "$W/gcmd.out" ] && { cat "$W/gcmd.out"; exit 0; }; sleep 0.1; done
echo "as.sh: timed out"; exit 1
