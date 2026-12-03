"""Round 5 groups for probe.py, run with DRAFT_PROBE_RESET_SYNC=none:
KEPT (a draft ended with unmarkText, then the nudge and a move past it),
REFUSE (the swap in a field that refuses the write, and what restores it)
and SYSNUDGE (insertText then the nudge in a system app)."""
import os
import time

from probe import field_node, op, run, step
from round3 import truth_row
from round4 import NUDGE, fresh, pushes, state

STARTS = [("end", "Hi ", 3), ("middle", "Hi there", 3)]


def group_kept(host):
    rewrites = host.field in ("controlled", "uppercase")
    host.open("Hi ", 3)
    for start, text, cursor in STARTS:
        if not fresh(host, text, cursor):
            yield (start, "not measured: the field did not reset", "", "")
            continue
        run([step(op("setMarked", text="abc"), then=500), step(op("unmark"), then=300)])
        before = truth_row(host)
        log = run(NUDGE)
        yield (start, "unmark + nudge", f"field before nudge {before}; after {truth_row(host)}", f"pushes {pushes(log)}")
        if rewrites:
            log = run([step(op("adjust", n=3), then=300)])
            yield (start, "adjust 3", f"field {truth_row(host)}", f"pushes {pushes(log)}")


def group_refuse(host):
    host.open("Hi ", 3)
    for start, text, cursor in STARTS:
        for fix in ("unmark", "setMarked empty", None):
            if not fresh(host, text, cursor):
                yield (start, "not measured: the field did not reset", "", "")
                continue
            run([step(op("setMarked", text="abc"), then=500), step(op("insert", text="XYZ"), then=300)])
            swapped = truth_row(host)
            log = run(NUDGE)
            yield (start, f"swap + nudge (then {fix or 'nothing'})", f"field after swap {swapped}; after nudge {truth_row(host)}",
                   f"pushes {pushes(log)}")
            if fix is None:
                continue
            ops = op("unmark") if fix == "unmark" else op("setMarked", text="")
            log = run([step(ops, then=400)])
            yield (start, fix, f"field {truth_row(host)}",
                   "exactly as before" if (host.truth(time.time()) or {}).get("text") == text else "NOT as before",
                   f"pushes {pushes(log)}")
            log = run(NUDGE)
            yield (start, f"{fix} then nudge", f"field {truth_row(host)}", f"pushes {pushes(log)}")


def group_sysnudge(host):
    host.open("Hi ", 3)
    ax = lambda: (field_node() or {}).get("AXValue")
    log = run([step(op("insert", text="abc"), then=600)])
    before = ax()
    log = run(NUDGE + [step(op("sample", label="after"), then=600)])
    yield ("insert abc + nudge", f"AX value before nudge {before!r}", f"after {ax()!r}", f"pushes {pushes(log)}")


GROUPS = {"KEPT": group_kept, "REFUSE": group_refuse, "SYSNUDGE": group_sysnudge}
