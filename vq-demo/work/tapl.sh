#!/bin/bash
# Tap the first element whose label equals $1 (optionally of type $2), using its frame centre.
cd "$(dirname "$0")"
read -r x y < <(axe describe-ui --udid FD2CD427-8A05-4F0F-B295-8A5A09A8CB51 2>/dev/null | python3 -c '
import json,sys
want, typ = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else None)
d = json.load(sys.stdin)
def walk(n):
    if n.get("AXLabel") == want and (typ is None or n.get("type") == typ):
        f = n["frame"]; print(round(f["x"] + f["width"] / 2), round(f["y"] + f["height"] / 2)); sys.exit()
    for c in n.get("children", []): walk(c)
for n in (d if isinstance(d, list) else [d]): walk(n)
' "$@")
[ -z "$x" ] && { echo "not found: $1"; exit 1; }
./ax.sh tap "$x" "$y" >/dev/null && echo "tapped $1 at $x,$y"
