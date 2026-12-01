#!/bin/bash
# One Mac take in TextEdit. The app plays a.wav then b.wav as the microphone
# (DebugDictationAudioFiles). Typing goes through the hidden Ghostty helper.
# usage: mac-take.sh <name>  -> <name>.mov, <name>.log, <name>.marks, <name>.txt
W=/Users/lobster/Documents/bbe/vq-demo/work
N=${1:-take}
cd "$W"
echo "$N" > gdoc.name; : > gprep.out; : > gtype.out; rm -f gstop
open -na Ghostty --args -e "$W/gdaemon.sh"
for i in $(seq 1 30); do [ -s gprep.out ] && break; sleep 0.5; done; grep -qx ok gprep.out || { echo "prep failed: $(cat gprep.out)"; touch gstop; exit 1; }
sleep 1
if [ -n "$PREFIX" ]; then
  printf '%s' "$PREFIX" > gtype.req
  for i in $(seq 1 60); do grep -q typed gtype.out && break; sleep 0.2; done; : > gtype.out
fi

log stream --level info --style compact --predicate 'subsystem CONTAINS "voiceiq"' > "$N.log" 2>&1 &
LOGPID=$!
ffmpeg -hide_banner -loglevel error -y -f avfoundation -pixel_format nv12 -framerate 30 -capture_cursor 0 -i "0:none" \
  -c:v libx264 -preset ultrafast -crf 16 "$N.mov" < /dev/null &
REC=$!
sleep 2
T0=$(date +%s.%N); : > "$N.marks"
mark() { printf "%5.1f %s\n" "$(echo "$(date +%s.%N) - $T0" | bc)" "$1" >> "$N.marks"; }

mark "dictation 1 start"; open -g "voiceiq://start-hands-free"; sleep 4.2
open -g "voiceiq://stop"; mark "dictation 1 stop"
sleep 5
mark "typing"; printf ' Typed by hand.' > gtype.req
for i in $(seq 1 60); do grep -q typed gtype.out && break; sleep 0.2; done; mark "typed"
sleep 1
mark "dictation 2 start"; open -g "voiceiq://start-hands-free"; sleep 3.4
open -g "voiceiq://stop"; mark "dictation 2 stop"
sleep 6
mark "end"
kill -INT $REC; wait $REC 2>/dev/null
kill $LOGPID
touch gstop
