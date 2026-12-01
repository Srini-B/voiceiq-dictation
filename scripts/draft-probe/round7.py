#!/usr/bin/env python3
"""Round 7: what names a place more narrowly than the host's bundle ID.

    round7.py dump NAME HOST [refocus|relaunch]   writes $STATE_DIR/r7/NAME.json
    round7.py diff NAME NAME [NAME...]            key paths whose values differ
    round7.py search NAME NEEDLE [NEEDLE...]      key paths whose value holds a needle
    round7.py callbacks HOST CASE                 pushes against textDidChange (question 4)
    round7.py cluster HOST                        the nudge over a cluster (question 5)

Run with DRAFT_PROBE_RESET_SYNC=none. The dump is the probe op `place`:
public traits, the controller's KVC readings, and every ivar under the
proxy, the last pushed `_UIInputViewControllerState` and the controller."""
import json
import os
import sys
import time

import probe
from probe import Host, op, run, step
from round3 import truth_row
from round4 import NUDGE

OUT = os.path.join(probe.STATE_DIR, "r7")
# Values that change on their own: counters, pointers, times, focus ids.
NOISE = ("documentIdentifier", "0x", "Date", "timestamp", "Timestamp", "sequence", "Sequence")


def dump(name, spec, how=None):
    host = Host(spec)
    if how == "refocus":
        host.act("refocus")
        time.sleep(3.0)
        if host.kind != "zoo":
            # Safari does not show the keyboard for a script's focus(): tap.
            probe.tap_field()
            time.sleep(2.0)
    elif how != "keep":
        host.open("Hi ", 3)
    time.sleep(0.5)
    log = run([step(op("adjust", n=-1), then=300), step(op("adjust", n=1), then=300),
               step(op("place", n=3), then=0)], timeout=60)
    flat = [e for e in log if e.get("flat")][-1]["flat"]
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, name + ".json"), "w") as handle:
        json.dump(flat, handle, ensure_ascii=False, indent=0, sort_keys=True)
    print(f"{name}: {len(flat)} readings")


def load(name):
    with open(os.path.join(OUT, name + ".json")) as handle:
        return json.load(handle)


def diff(names):
    dumps = [load(n) for n in names]
    keys = sorted(set().union(*dumps))
    for key in keys:
        values = [d.get(key, "<absent>") for d in dumps]
        if len(set(values)) > 1 and not any(n in key or any(n in str(v) for v in values) for n in NOISE[:1]):
            print(key, "|", " | ".join(repr(v[:160]) for v in values))


def search(name, needles):
    flat = load(name)
    for key, value in sorted(flat.items()):
        for needle in needles:
            if needle.lower() in value.lower() or needle.lower() in key.lower():
                print(f"{needle!r} in {key} = {value[:200]!r}")


def callbacks(spec, case):
    host = Host(spec)
    text, cursor = ("Hi there", 3) if case == "refused" else ("Hi ", 3)
    host.open(text, cursor)
    host.reset(text, cursor)
    steps = [step(op("setMarked", text="abc"), then=500), step(op("insert", text="XYZ"), then=150),
             step(op("sample", label="150ms after insert"), then=400)]
    if case == "nudge":
        steps += NUDGE
    log = run(steps)
    print(f"## {spec} {case}; field {truth_row(host)}")
    for e in log:
        if e.get("event") == "hostState":
            f = e.get("fields") or {}
            print(f"push {e['arrivedMs']} ms: before={f.get('contextBeforeInput')!r} marked={f.get('markedText')!r} "
                  f"after={f.get('contextAfterInput')!r}")
        elif e.get("event", "").endswith("Change") or e.get("event") == "sample":
            print(f"{e['event']} {e.get('label', '')} {e.get('ms')} ms: public before={e.get('before')!r} after={e.get('after')!r}")
        elif e.get("event") == "op":
            print(f"op {e['op']} {e.get('text', e.get('n', ''))!r} {e.get('ms')} ms")


def cluster(spec):
    host = Host(spec)
    host.open("Hi ", 3)
    for written in ["so long 👋", "so long 👨‍👩‍👧‍👦", "so long வணக்கம்"]:
        if not host.reset("Hi ", 3):
            print(written, "not measured: reset failed")
            continue
        run([step(op("setMarked", text="so long"), then=500), step(op("insert", text=written), then=400)])
        before = truth_row(host)
        log = run(NUDGE)
        pushes = [f"{e['arrivedMs']}ms {(e.get('fields') or {}).get('contextBeforeInput')!r}|{(e.get('fields') or {}).get('contextAfterInput')!r}"
                  for e in log if e.get("event") == "hostState"]
        print(f"{written!r} | before nudge {before} | after {truth_row(host)} | pushes {'; '.join(pushes) or 'none'}")


if __name__ == "__main__":
    command, *args = sys.argv[1:]
    if command == "dump":
        dump(args[0], args[1], args[2] if len(args) > 2 else None)
    elif command == "diff":
        diff(args)
    elif command == "search":
        search(args[0], args[1:])
    elif command == "callbacks":
        callbacks(args[0], args[1])
    elif command == "cluster":
        cluster(args[0])
