#!/usr/bin/env python3
# p50/p90/max per run and pooled per build; percentiles by linear interpolation
# between closest ranks: sorted x, k = (n-1)*p, value = x[floor k] + (k - floor k)*(x[ceil k] - x[floor k]).
import json

def pct(xs, p):
    xs = sorted(xs); k = (len(xs) - 1) * p / 100; f = int(k); c = min(f + 1, len(xs) - 1)
    return xs[f] + (xs[c] - xs[f]) * (k - f)

def finals(path):
    return [json.loads(l)["final_ms"] for l in open(path) if l.strip() and json.loads(l)["n"] >= 2]

runs = {"0.8.0 run 1": "run080b.jsonl", "0.8.0 run 2": "run0802.jsonl",
        "branch run 1": "runbr.jsonl", "branch run 2": "runbr2.jsonl"}
data = {k: finals(v) for k, v in runs.items()}
for k, xs in data.items():
    print(f"{k}: N={len(xs)} {xs} p50 {pct(xs,50):.0f} p90 {pct(xs,90):.0f} max {max(xs)}")
for b in ("0.8.0", "branch"):
    xs = data[f"{b} run 1"] + data[f"{b} run 2"]
    print(f"{b} pooled: N={len(xs)} p50 {pct(xs,50):.0f} p90 {pct(xs,90):.0f} max {max(xs)}")
