#!/bin/bash
# iPhone take in Messages through the VoiceiQ keyboard.
# The app was launched with VOICEIQ_SIMULATED_MIC=$W/simmic.wav; each
# dictation reads whatever that file holds when it starts and stops.
# usage: ios-take.sh <name>  -> <name>.mov, <name>.marks
W=/Users/lobster/Documents/bbe/vq-demo/work
U=FD2CD427-8A05-4F0F-B295-8A5A09A8CB51
N=${1:-itake}
cd "$W"
key() { ./ax.sh tap "$1" "$2" >/dev/null; }
MIC="374 570"
T0=$(date +%s.%N); : > "$N.marks"
mark() { printf "%5.1f %s\n" "$(echo "$(date +%s.%N) - $T0" | bc)" "$1" >> "$N.marks"; }

cp s1.wav simmic.wav
xcrun simctl io $U recordVideo --codec=h264 --force "$N.mov" > "$N.rec.log" 2>&1 &
REC=$!
sleep 2.5; T0=$(date +%s.%N)
mark "dictation 1 start"; key $MIC; sleep 2.5; key $MIC; mark "dictation 1 stop"
sleep 6
mark "typing"
key 201 786            # space

key 280 732; key 340 624; key 182 624; key 103 624; key 122 678   # N o t e d
mark "typed"
cp s2.wav simmic.wav
sleep 1
mark "dictation 2 start"; key $MIC; sleep 2.5; key $MIC; mark "dictation 2 stop"
sleep 7
mark "end"
kill -INT $REC; wait $REC 2>/dev/null
