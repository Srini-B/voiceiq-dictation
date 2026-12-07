#!/usr/bin/env python3
"""The simulator's screen through axe's accessibility tree.

    ui.py value LABEL        prints the AXValue of the first element labelled LABEL
    ui.py tap LABEL [TYPE]   taps the first element labelled LABEL (of TYPE); exit 1 if none

Every query loads accessibility bundles into each process on screen (about
8 MB in the keyboard), so check.sh queries only while no measured keyboard
process is up. Taps go through axe touch, which loads nothing."""
import json
import os
import subprocess
import sys
import time

D = os.environ["D"]


def elements():
    # For 35-45 s after boot, and longer while another job loads the Mac,
    # axe times out creating its automation session.
    deadline = time.time() + 180
    while True:
        run = subprocess.run(["axe", "describe-ui", "--udid", D], capture_output=True, text=True)
        if run.returncode == 0 or time.time() > deadline:
            break
        time.sleep(3)
    run.check_returncode()
    stack = list(json.loads(run.stdout))
    while stack:
        node = stack.pop(0)
        yield node
        stack[:0] = node.get("children") or []


def find(label, kind=None):
    for node in elements():
        if node.get("AXLabel") == label and node.get("frame") and (kind is None or node.get("type") == kind):
            return node
    return None


def main():
    action, label, kind = sys.argv[1], sys.argv[2], (sys.argv[3] if len(sys.argv) > 3 else None)
    node = find(label, kind)
    # A screen still coming up: look twice more before giving up on a tap.
    for _ in range(2 if action == "tap" else 0):
        if node is not None:
            break
        time.sleep(2)
        node = find(label, kind)
    if node is None:
        sys.exit(1)
    if action == "value":
        print(node.get("AXValue") or "")
        return
    # iOS 27 labels a switch's whole row; only the switch inside it toggles.
    switch = next((c for c in node.get("children") or []
                   if node.get("subrole") == "AXSwitch" and c.get("subrole") == "AXSwitch" and c.get("frame")), None)
    frame = (switch or node)["frame"]
    subprocess.run(["axe", "touch", "-x", str(round(frame["x"] + frame["width"] / 2)),
                    "-y", str(round(frame["y"] + frame["height"] / 2)), "--down", "--up", "--delay", "0.1",
                    "--udid", D], check=True, capture_output=True)


if __name__ == "__main__":
    main()
