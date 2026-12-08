#!/usr/bin/env python3
"""Cross-meeting voice distances from DiarizeProbe output, for the
thresholds in SpeakerVoices (docs/MEETINGS.md, Names from voices).
Usage: voices.py DIR, where DIR/diarize holds DiarizeProbe's ami-<meeting>-<far|room>.json,
and DIR/references prepare.py's ami-<meeting>-reference.json and
ami-speakers.json (each meeting's AMI letter -> role and global speaker id,
from the corpus's meetings.xml).
Each cluster is mapped to the AMI person it overlaps most (kept if >=70% pure);
prints same-person vs different-person distances between clusters of
different meetings, and a match simulation: enroll each person from one
meeting, name clusters in the others with threshold T and margin M."""
import json, math, sys, itertools, os
from collections import defaultdict
D = sys.argv[1]
spk = json.load(open(f"{D}/references/ami-speakers.json"))
role = {"Project Manager": "PM", "Marketing Expert": "ME", "Industrial Designer": "ID", "User Interface Designer": "UI"}

def unit(v):
    n = math.sqrt(sum(x*x for x in v)) or 1
    return [x/n for x in v]

def person(meeting, r):
    if r.startswith("Speaker "): return spk[meeting][r[-1]]["global_name"]
    for v in spk[meeting].values():
        if v["role"] == role[r]: return v["global_name"]

clusters = []  # (meeting, kind, cid, person, purity, seconds, centroid, chunks)
for f in sorted(os.listdir(f"{D}/diarize")):
    if not f.startswith("ami-") or not f.endswith(".json"): continue
    meeting, kind = f[4:-5].rsplit("-", 1)
    p = json.load(open(f"{D}/diarize/{f}"))
    ref = json.load(open(f"{D}/references/ami-{meeting}-reference.json"))["segments"]
    ov = defaultdict(lambda: defaultdict(float))
    for s in p["segments"]:
        for r in ref:
            x = min(s["end"], r["end"]) - max(s["start"], r["start"])
            if x > 0: ov[s["speaker"]][r["speaker"]] += x
    sums, counts = {}, defaultdict(int)
    for c in p["chunks"]:
        e = unit(c["embedding"]); s = sums.setdefault(c["speaker"], [0.0]*len(e))
        for i, x in enumerate(e): s[i] += x
        counts[c["speaker"]] += 1
    for cid, o in ov.items():
        if cid not in sums: continue
        top = max(o, key=o.get); tot = sum(o.values())
        clusters.append(dict(m=meeting, k=kind, c=cid, p=person(meeting, top), pur=o[top]/tot, sec=tot, v=unit(sums[cid]), n=counts[cid]))

def dist(a, b): return 1 - sum(x*y for x, y in zip(a, b))
pure = [c for c in clusters if c["pur"] >= 0.7]
same, diff = [], []
for a, b in itertools.combinations(pure, 2):
    if a["m"] == b["m"]: continue
    (same if a["p"] == b["p"] else diff).append((dist(a["v"], b["v"]), a, b))
same.sort(key=lambda t: t[0]); diff.sort(key=lambda t: t[0])
q = lambda xs, f: xs[min(len(xs)-1, int(f*len(xs)))][0]
print(f"clusters {len(clusters)} pure {len(pure)}; same-person pairs {len(same)}, different {len(diff)}")
if same: print("same: min %.3f p50 %.3f p90 %.3f max %.3f" % (same[0][0], q(same, .5), q(same, .9), same[-1][0]))
else: print("same: none (no person in two meetings)")
if diff: print("diff: min %.3f p10 %.3f p50 %.3f" % (diff[0][0], q(diff, .1), q(diff, .5)))
else: print("diff: none")
for d, a, b in diff[:6]: print("  closest diff %.3f %s/%s %s(%s) vs %s/%s %s(%s)" % (d, a["m"], a["k"], a["p"], a["c"], b["m"], b["k"], b["p"], b["c"]))
for d, a, b in same[-6:]: print("  farthest same %.3f %s/%s %s vs %s/%s" % (d, a["m"], a["k"], a["p"], b["m"], b["k"]))

# Simulation: enroll from meeting E (each pure cluster's voice under its person),
# name every cluster (pure or not) of every other meeting.
for T, M in [(0.2, 0.05), (0.25, 0.05), (0.3, 0.05), (0.3, 0.1), (0.35, 0.1), (0.4, 0.1)]:
    right = wrong = missed = 0
    for E in ["ES2004a", "ES2004b", "ES2004c", "ES2004d", "IS1009a", "TS3003a"]:
        known = defaultdict(list)
        for c in pure:
            # As the app: a voice under 5 s teaches nobody.
            if c["m"] == E and c["sec"] >= 5: known[c["p"]].append(c["v"])
        for m in set(c["m"] for c in clusters) - {E}:
            for kind in ("far", "room"):
                cs = [c for c in clusters if c["m"] == m and c["k"] == kind]
                pairs = []
                for c in cs:
                    if c["sec"] < 5: continue
                    r = sorted((min(dist(c["v"], v) for v in vs), p) for p, vs in known.items())
                    if not r or r[0][0] > T or (len(r) > 1 and r[1][0] - r[0][0] < M): 
                        if c["p"] in known and c["pur"] >= 0.7: missed += 1
                        continue
                    pairs.append((r[0][0], c, r[0][1]))
                given = set()
                for d, c, p in sorted(pairs, key=lambda t: t[0]):
                    if p in given: 
                        if c["p"] in known and c["pur"] >= 0.7: missed += 1
                        continue
                    given.add(p)
                    if p == c["p"]: right += 1
                    else: wrong += 1
    print(f"T={T} M={M}: right {right} wrong {wrong} missed {missed}")
