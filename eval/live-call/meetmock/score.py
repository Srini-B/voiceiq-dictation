#!/usr/bin/env python3
"""Score VoiceiQ's speaker names on a Meet mock recording.

Usage: score.py MEETING_FOLDER truth.json

The far track's first sound is the mock's first turn (truth[0].start in the
mock's own clock); that fixes the offset between the two clocks. Each
far-side speaker in transcript.json is the truth name its segments overlap
most. A speaker is right when VoiceiQ named it that name, wrong when it named
it anything else, unnamed otherwise. Prints JSON; exit 1 on any wrong name.
"""
import array, json, math, os, subprocess, sys

folder, truth = sys.argv[1], json.load(open(sys.argv[2]))
pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", os.path.join(folder, "system.caf"), "-ac", "1", "-ar", "8000",
                      "-f", "s16le", "-"], check=True, capture_output=True).stdout
samples = array.array("h"); samples.frombytes(pcm)
window = 800  # 100 ms
levels = [math.sqrt(sum(v * v for v in samples[i:i + window]) / window) for i in range(0, len(samples) - window, window)]
floor = sorted(levels)[len(levels) // 10]
onset = next(i for i, x in enumerate(levels) if x > max(floor * 8, 100)) * 0.1
offset = onset - truth[0]["start"]

transcript = json.load(open(os.path.join(folder, "transcript.json")))
meta = json.load(open(os.path.join(folder, "meta.json")))
named = {k: v["name"] for k, v in ((meta.get("screenNames") or {}).get("speakers") or {}).items()}
named.update({k: v for k, v in (meta.get("speakerNames") or {}).items() if v})

overlap = {}
for seg in transcript:
    if seg.get("speaker") == "you" or seg.get("start") is None:
        continue
    s, e = seg["start"] - offset, seg["end"] - offset
    for row in truth:
        o = max(0.0, min(e, row["end"]) - max(s, row["start"]))
        if o:
            overlap.setdefault(seg["speaker"], {}).setdefault(row["name"], 0.0)
            overlap[seg["speaker"]][row["name"]] += o

rows, wrong = [], 0
for speaker, by in sorted(overlap.items()):
    true = max(by, key=by.get)
    got = named.get(speaker)
    verdict = "unnamed" if got is None else "right" if got == true else "wrong"
    wrong += verdict == "wrong"
    rows.append({"speaker": speaker, "truth": true, "share": round(by[true] / sum(by.values()), 2), "named": got, "verdict": verdict})
print(json.dumps({"offset": round(offset, 2), "speakers": rows, "right": sum(r["verdict"] == "right" for r in rows),
                  "wrong": wrong, "unnamed": sum(r["verdict"] == "unnamed" for r in rows),
                  "screen": meta.get("screenNames")}, indent=1))
sys.exit(1 if wrong else 0)
