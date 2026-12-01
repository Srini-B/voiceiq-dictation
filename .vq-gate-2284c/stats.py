#!/usr/bin/env python3
# stats.py run.jsonl [log_start_file]  — the 13 timed dictations (#2-#14):
# key-up to last change in TextEdit, p50/p90 by linear interpolation, max;
# and the app's own "key-up to done" lines from the debug log after log_start.
import json, re, sys, os

def pct(xs, p):
    xs = sorted(xs); k = (len(xs) - 1) * p / 100; f = int(k); c = min(f + 1, len(xs) - 1)
    return xs[f] + (xs[c] - xs[f]) * (k - f)

recs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
timed = [r for r in recs if r["n"] >= 2]
finals = [r["final_ms"] for r in timed]
print("n:", [r["n"] for r in timed])
print("final_ms:", finals)
print("draft_ms:", [r["draft_ms"] for r in timed])
print("issues:", [(r["n"], k) for r in recs for k in ("timed_out", "focus_lost_after_keyup") if r.get(k)]
      + [(r["n"], "baseline changed") for r in recs if not r.get("baseline_kept", True)])
print(f"TextEdit key-up→final N={len(finals)} p50 {pct(finals,50):.0f} p90 {pct(finals,90):.0f} max {max(finals)} ms")
if len(sys.argv) > 2:
    start = int(open(sys.argv[2]).read().strip())
    log = os.path.expanduser("~/Library/Logs/VoiceiQ/debug-2026-11-30-app.log")
    lines = open(log, errors="replace").read().splitlines()[start:]
    done = [int(m.group(1)) for l in lines if (m := re.search(r"key-up to done (\d+)ms", l))]
    print("app key-up to done (all, incl. warm-up):", done)
    if len(done) >= 14:
        d = done[1:14]
        print(f"app key-up to done #2-#14 p50 {pct(d,50):.0f} p90 {pct(d,90):.0f} max {max(d)} ms")
