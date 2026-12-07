#!/usr/bin/env python3
"""Whole dictations through the app, not the probe's stand-in: the keyboard's
mic key, the app's DictationCoordinator with a simulated transcript
(`SimulatedTranscription`, Debug Simulator builds only), KeyboardInserter's
draft offer and delivery, and the keyboard's draft, swap and check.

    realpath.py HOST [RUNS]

RUNS dictations, each in a fresh input session of HOST, which starts as
"Hi ". Prints the field's own text after each, the drafts marked, and the
keyboard's writes, checks and declined offers. The app's own timings are in
its session log (Settings › Advanced, or Library/Caches/session-log.txt in
its data container)."""
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import everywhere  # noqa: E402
import probe  # noqa: E402
from probe import Host, ZOO_ID, op, run, sh, step, wait_attached  # noqa: E402

HEARD, WRITTEN = "so this is what i said", "So this is what I wrote."


def main():
    spec = sys.argv[1]
    runs = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    host = Host(spec)
    device = probe.udid()
    sh("xcrun", "simctl", "privacy", device, "grant", "microphone", "io.blue.voiceiq.ios")
    # The Simulator has no microphone: the app records this file instead.
    mic = os.path.join(probe.STATE_DIR, "mic.wav")
    if not os.path.exists(mic):
        sh("say", "-o", mic, "--data-format=LEI16@16000", HEARD)
    env = dict(os.environ, SIMCTL_CHILD_VOICEIQ_SIMULATED_MIC=mic,
               SIMCTL_CHILD_VOICEIQ_SIMULATED_TRANSCRIPT=f"{HEARD}|{WRITTEN}|900")
    subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", device,
                    "io.blue.voiceiq.ios"], env=env, check=True)
    time.sleep(4)
    for i in range(runs):
        host.open("Hi ", 3)
        if i == 0:
            run([step(op("forgetPlaces"), op("pReset"), then=300)])
        try:
            run([step(op("mic"), then=1500)], timeout=8)
        except RuntimeError:
            # The app came forward to start recording: back to the host, as
            # its back link would. Safari and system apps too, or the run's
            # dictation goes nowhere.
            time.sleep(2)
            back = {"zoo": ZOO_ID, "zooweb": ZOO_ID, "safari": "com.apple.mobilesafari"}.get(host.kind)
            if host.kind == "app":
                back = host.field.split(":")[0]
            if back:
                sh("xcrun", "simctl", "launch", device, back)
            wait_attached(time.time() - 1, timeout=15)
            time.sleep(1)
        log = run([step(op("mic"), then=7000), step(op("sample", label="end"))], timeout=40)
        final = everywhere.page_report(host) if host.kind in ("safari", "zooweb") else host.truth(time.time())
        print(f"run {i + 1}: field {final and final.get('text')!r}, selected {final and final.get('selected')}, "
              f"drafts marked {everywhere.drafts_shown(log)}")
        for entry in log:
            if entry.get("event") in ("check", "declined", "write"):
                print(f"  {entry.get('at', 0):.3f} {entry['event']} {entry.get('argument', '')!r} "
                      f"{entry.get('outcome', '')} {entry.get('reason', '')} {entry.get('tookMs', '')}")


if __name__ == "__main__":
    main()
