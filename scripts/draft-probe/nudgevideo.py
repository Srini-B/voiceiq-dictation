#!/usr/bin/env python3
"""Records the screen while the nudge runs after today's swap (question 6
of round 7), then prints the caret's column in every frame.

    nudgevideo.py HOST OUT.mov"""
import os
import signal
import subprocess
import sys
import time

import probe
from probe import Host, op, run, step
from round4 import NUDGE

spec, out = sys.argv[1], sys.argv[2]
host = Host(spec)
host.open("Hi ", 3)
run([step(op("setMarked", text="abc"), then=500), step(op("insert", text="XYZ"), then=800)])
frame = probe.field_frame()
recorder = subprocess.Popen(["xcrun", "simctl", "io", probe.udid(), "recordVideo", "--codec=h264", "--force", out],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2.0)
started = time.time()
log = run(NUDGE)
time.sleep(1.0)
recorder.send_signal(signal.SIGINT)
recorder.wait(timeout=20)
moves = [(e.get("op"), e.get("n"), e.get("ms")) for e in log if e.get("event") == "op"]
print(f"nudge began {started - 2.0:.2f} s into the recording (approx.); ops {moves}")
print(f"field frame (points) {frame}")
if frame:
    s = 3
    x, y, w, h = int(frame["x"] * s), int(frame["y"] * s), int(frame["width"] * s), int(min(frame["height"], 44) * s)
    print(subprocess.run([sys.executable, os.path.join(probe.HERE, "caretframes.py"), out, str(x), str(y), str(w), str(h)],
                         capture_output=True, text=True).stdout)
