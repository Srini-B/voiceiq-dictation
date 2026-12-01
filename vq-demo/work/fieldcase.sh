#!/bin/bash
# fieldcase.sh <name>: with the target field focused and its caret at the end,
# dictate long.wav (the next DebugDictationAudioFiles entry), capture the
# screen every 0.4 s from the stop until 6 s after, and log VoiceiQ.
W=/Users/lobster/Documents/bbe/vq-demo/work
N=$1; D="$W/fc-$N"; rm -rf "$D"; mkdir -p "$D"
log stream --level info --style compact --predicate 'subsystem CONTAINS "voiceiq" AND process == "VoiceiQ"' > "$D/log.txt" 2>&1 &
LP=$!
sleep 1
screencapture -x "$D/00-before.png"
open -g "voiceiq://start-hands-free"; sleep 15.6
open -g "voiceiq://stop"
T0=$(date +%s.%N)
for i in $(seq -w 1 16); do
  screencapture -x "$D/s$i.png"
  printf "s%s %.1f\n" "$i" "$(echo "$(date +%s.%N) - $T0" | bc)" >> "$D/times.txt"
  sleep 0.25
done
sleep 2; screencapture -x "$D/99-after.png"
kill $LP
grep -E "debug audio|draft|caret|inserted via|Inserted|cleanup \(" "$D/log.txt" | cut -c1-260 > "$D/key-lines.txt"
