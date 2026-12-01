#!/bin/bash
# Branch session B: warm-up dictations until the OCR returns text, then 6 dense
# late looks (doc3 in front from 0.6 s before key-up), then the 3 live checks.
set -u
cd "$(dirname "$0")"
D=io.blue.voiceiq
LOG=~/Library/Logs/VoiceiQ/debug-2026-11-30-app.log
start=$(cat log_start_sb)
one() { defaults write $D DebugDictationAudioFiles -array "$1"; sleep 0.5; }
reads_since() { tail -n +$(( $1 + 1 )) $LOG | grep -c "read screen context"; }
n=0
for i in $(seq 1 14); do
  n=$((n+1)); mark=$(wc -l < $LOG)
  one /Users/Shared/vq-latency/d02.wav
  N0=$((40+n-1)) ./vqh2 run warm.jsonl /Users/Shared/vq-latency/d02.wav | cut -c1-70
  r=$(reads_since $mark); echo "warm-up $n: reads logged $r"
  [ "$r" -gt 0 ] && break
done
k=20
for clip in d05 d10 d13 d11 d08 d14; do
  k=$((k+1))
  one /Users/Shared/vq-latency/$clip.wav
  N=$k ./vqh2 live dense dense.jsonl /Users/Shared/vq-latency/$clip.wav > dense_$k.json
  python3 -c "import json;r=json.load(open('dense_$k.json'));print('dense',r['n'],r['wav'].split('/')[-1],'final',r['final_ms'],'doc3_unchanged',r['doc3_unchanged'],'baseline_kept',r['baseline_kept'],'events',[(e['what'][:9],e['t_s'],e['ok']) for e in r['events']])"
  sleep 2
done
for s in "tab live1 101" "window live2 102" "late live3 103"; do
  set -- $s
  one /Users/Shared/vq-latency/$2.wav
  N=$3 ./vqh2 live $1 live.jsonl /Users/Shared/vq-latency/$2.wav > live_$3.json
  python3 -c "import json;r=json.load(open('live_$3.json'));print('live',r['n'],'$1','final',r['final_ms'],'focus',r['focus_lost_after_keyup'],'events',[(e['what'][:12],e['t_s'],e['ok']) for e in r['events']])"
  sleep 2
done
echo SESSION_B_DONE
