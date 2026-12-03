#!/usr/bin/env python3
"""Score VoiceiQ's speaker names on a Meet mock recording.

Usage: score.py MEETING_FOLDER truth.json

The offset between the mock's clock and the recording's is the shift that
best lines up truth.json's turns with sound on the far track: +1 for each
0.1 s that is loud inside a turn, -1 for each that is loud between turns.
The first sound would not do: the page's first load before the README's
reload reaches the recording too (Mac mini, 2026-12-03: 0.4 s in one run
and 9 s in another, which turned two right names into wrong ones), and a
chime after the audio, or a quiet stretch inside it, misleads any rule
about silence (Neon on #239). Each far-side speaker in transcript.json is
the truth name its segments overlap most. A speaker is right when VoiceiQ
named it that name, wrong when it named it anything else, unnamed
otherwise. Prints JSON; exits 1 on any wrong name, and 2 when no far-side
speech lines up with the truth at all.
"""
import array, json, math, os, subprocess, sys

folder, truth = sys.argv[1], json.load(open(sys.argv[2]))
pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", os.path.join(folder, "system.caf"), "-ac", "1", "-ar", "8000",
                      "-f", "s16le", "-"], check=True, capture_output=True).stdout
samples = array.array("h"); samples.frombytes(pcm)
window = 800  # 100 ms
levels = [math.sqrt(sum(v * v for v in samples[i:i + window]) / window) for i in range(0, len(samples) - window, window)]
if not levels:
    sys.exit("no audio on the far track")
floor = sorted(levels)[len(levels) // 10]
loud = [x > max(floor * 8, 100) for x in levels]
turn = [False] * int(math.ceil(truth[-1]["end"] * 10))
for row in truth:
    for i in range(int(row["start"] * 10), int(row["end"] * 10)):
        turn[i] = True
def fit(shift):
    return sum((1 if inside else -1) for i, inside in enumerate(turn) if 0 <= i + shift < len(loud) and loud[i + shift])
best = max(range(-len(turn), len(loud)), key=fit)
offset = best * 0.1

transcript = json.load(open(os.path.join(folder, "transcript.json")))
meta = json.load(open(os.path.join(folder, "meta.json")))
named = {k: v["name"] for k, v in ((meta.get("screenNames") or {}).get("speakers") or {}).items()}
named.update({k: v for k, v in (meta.get("speakerNames") or {}).items() if v})

overlap = {}
for seg in transcript:
    if seg.get("speaker") == "you" or seg.get("start") is None or seg.get("end") is None:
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
if not rows:
    print("no far-side speech overlaps the truth", file=sys.stderr)
    sys.exit(2)
print(json.dumps({"offset": round(offset, 2), "speakers": rows, "right": sum(r["verdict"] == "right" for r in rows),
                  "wrong": wrong, "unnamed": sum(r["verdict"] == "unnamed" for r in rows),
                  "screen": meta.get("screenNames")}, indent=1))
sys.exit(1 if wrong else 0)
