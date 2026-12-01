#!/usr/bin/env python3
"""Records the screen while a whole dictation runs through the shipped
draft, swap and check, then prints the caret's column in every frame, so
the frames with the caret one character back (the check's nudge) can be
counted.

    checkvideo.py HOST OUT.mov"""
import os
import signal
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe  # noqa: E402
from everywhere import RAW, WRITTEN, dictation  # noqa: E402
from probe import Host, op, run, step  # noqa: E402

spec, out = sys.argv[1], sys.argv[2]
host = Host(spec)
host.open("Hi ", 3)
run([step(op("forgetPlaces"), op("pReset"), then=200)])
frame = probe.field_frame()
recorder = subprocess.Popen(["xcrun", "simctl", "io", probe.udid(), "recordVideo", "--codec=h264", "--force", out],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2.0)
log = run(dictation("d1", RAW, WRITTEN) + [step(op("idle"), then=800)])
time.sleep(1.0)
recorder.send_signal(signal.SIGINT)
recorder.wait(timeout=20)
for entry in log:
    if entry.get("event") == "check":
        print(f"check {entry.get('outcome')} in {entry.get('tookMs')} ms: {entry.get('trace')}")
print(f"field frame (points) {frame}")
if frame:
    s = 3
    x, y, w, h = int(frame["x"] * s), int(frame["y"] * s), int(frame["width"] * s), int(min(frame["height"], 44) * s)
    print(subprocess.run([sys.executable, os.path.join(probe.HERE, "caretframes.py"), out, str(x), str(y), str(w), str(h)],
                         capture_output=True, text=True).stdout)
