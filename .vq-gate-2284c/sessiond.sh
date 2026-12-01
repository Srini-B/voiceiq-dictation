#!/bin/bash
cd "$(dirname "$0")"
for s in "tab live1 111" "window live2 112" "late live3 113"; do
  set -- $s
  defaults write io.blue.voiceiq DebugDictationAudioFiles -array /Users/Shared/vq-latency/$2.wav; sleep 0.5
  N=$3 ./vqh2 live $1 live2.jsonl /Users/Shared/vq-latency/$2.wav > live_$3.json
  python3 -c "import json;r=json.load(open('live_$3.json'));print('live',r['n'],'$1','final',r['final_ms'],'focus',r['focus_lost_after_keyup'],[(e['what'][:12],e['t_s'],e['ok']) for e in r['events']])"
  sleep 2
done
echo SESSION_D_DONE
