#!/usr/bin/env python3
# Samples the phys_footprint of the simulator's VoiceIQKeyboard every ~70 ms: D=<udid> sample.py out.log
# Line: epoch pid footprint_MB kernel_peak_MB ("epoch - 0" while no keyboard process exists).
import os, re, subprocess, sys, time
D = os.environ["D"]
out = open(sys.argv[1], "a", buffering=1)
def kb_pid():
    r = subprocess.run(["pgrep", "-f", "VoiceIQKeyboard.appex/VoiceIQKeyboard"], capture_output=True, text=True)
    for p in r.stdout.split():
        a = subprocess.run(["ps", "-o", "args=", "-p", p], capture_output=True, text=True).stdout
        if D in a: return p
    return None
pid, last_lookup = None, 0
while True:
    now = time.time()
    if pid is None or now - last_lookup > 1.0:
        pid, last_lookup = kb_pid(), now
    if pid is None:
        out.write(f"{now:.3f} - 0\n"); time.sleep(0.1); continue
    r = subprocess.run(["footprint", "-p", pid, "-f", "bytes", "--noCategories"], capture_output=True, text=True)
    m = re.search(r"phys_footprint: (\d+) B", r.stdout)
    pk = re.search(r"phys_footprint_peak: (\d+) B", r.stdout)
    if not m or not pk:
        pid = None; continue
    mb = lambda x: int(x.group(1)) / 1048576
    out.write(f"{time.time():.3f} {pid} {mb(m):.2f} {mb(pk):.2f}\n")
    time.sleep(0.03)
