#!/bin/bash
# Six extra dense late looks with doc3 in front from 0.9 s before key-up.
cd "$(dirname "$0")"
k=30
for clip in d05 d10 d13 d11 d08 d14; do
  k=$((k+1))
  defaults write io.blue.voiceiq DebugDictationAudioFiles -array /Users/Shared/vq-latency/$clip.wav; sleep 0.5
  LEAD=0.9 N=$k ./vqh3 live dense dense9.jsonl /Users/Shared/vq-latency/$clip.wav > dense9_$k.json
  python3 -c "import json;r=json.load(open('dense9_$k.json'));print('dense0.9',r['n'],'final',r['final_ms'],[(e['at'][11:],e['ok']) for e in r['events']])"
  sleep 2
done
echo SESSION_C_DONE
