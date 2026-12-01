#!/bin/bash
# Dump the simulator's accessibility tree as one line per labelled element.
axe describe-ui --udid FD2CD427-8A05-4F0F-B295-8A5A09A8CB51 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin)
def walk(n):
    l=n.get("AXLabel"); v=n.get("AXValue"); t=n.get("type"); f=n.get("frame")
    if (l or v) and t!="Slider": print(t, repr(l)[:70], repr(v)[:50], [round(f[k]) for k in ("x","y","width","height")] if f else "")
    for c in n.get("children",[]): walk(c)
for n in (d if isinstance(d,list) else [d]): walk(n)'
