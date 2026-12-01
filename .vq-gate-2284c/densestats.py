#!/usr/bin/env python3
# For each dense_*.json / live_*.json: the app log lines of that dictation.
import json, re, sys, glob
L = open('/Users/lobster/Library/Logs/VoiceiQ/debug-2026-11-30-app.log', errors='replace').read().splitlines()
pat = re.compile(r"debug audio|read screen context|waited|timing: transcript|call cleanup|key-up to done|AXInserter|inserted via|chip")
for f in sys.argv[1:]:
    r = json.load(open(f))
    a, k = r['start'][11:], r['key_up'][11:]
    h, m, s = k.split(':'); end = f"{h}:{m}:{float(s)+6:06.3f}" if float(s) + 6 < 60 else f"{h}:{int(m)+1:02d}:{float(s)-54:06.3f}"
    print(f"== #{r['n']} {r['scenario']} {r['wav'].split('/')[-1]} start {a} key-up {k} events {[(e['what'], e['at'][11:]) for e in r['events']]} harness final {r['final_ms']}")
    for l in L:
        t = l[11:23]
        if a[:-1] <= t <= end and pat.search(l):
            l = re.sub(r" id=[A-F0-9-]+", "", l); l = re.sub(r"timing [A-F0-9-]+:", "timing:", l)
            print("   ", t, l[l.index(']') + 2:][:150])
