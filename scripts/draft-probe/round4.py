"""Round 4 group for probe.py: after today's swap (marked draft, then one
insert) in a script-rewritten field, can the keyboard see the stray draft
and take it out? Run with DRAFT_PROBE_RESET_SYNC=none; every nudge here is
-1 then +1, each alone in a turn and followed by 300 ms, which outlasts
Safari's second push (about 10 ms after the first)."""
import os
import time

from probe import LONG_RAW, op, run, step
from round3 import truth_row

NUDGE = [step(op("adjust", n=-1), then=300), step(op("adjust", n=1), then=300)]
TAMIL = "வணக்கம் 👋"


def pushes(log):
    return "; ".join(
        f"{e['ms']}ms {(e.get('fields') or {}).get('contextBeforeInput', '')[-40:]!r}|"
        f"{(e.get('fields') or {}).get('contextAfterInput', '')!r} ({len((e.get('fields') or {}).get('contextBeforeInput') or '')})"
        for e in log if e.get("event") == "hostState") or "no push"


def copy(log):
    s = [e for e in log if e.get("event") == "sample"]
    return f"copy {s[-1].get('before')!r}|{s[-1].get('after')!r}" if s else ""


def state(host):
    t = host.truth(time.time())
    return (t["text"], tuple(t.get("selected") or [])) if t else None


def fresh(host, text, cursor):
    if not host.reset(text, cursor):
        return False
    run(NUDGE)
    return True


def swap_and_nudge(host, label, draft, typed, unmark=False):
    """Step 1 or 3: the draft marked, 500 ms, `typed` inserted in one turn,
    300 ms, then the nudge."""
    run([step(op("setMarked", text=draft), then=500), step(*[op("insert", text=t) for t in typed], then=300)])
    before = truth_row(host)
    pre = state(host)
    log = run(([step(op("unmark"), then=300)] if unmark else []) + NUDGE)
    changed = "unchanged" if state(host) == pre else "CHANGED"
    return (label, f"before nudge {before}", f"after {truth_row(host)}", changed, f"pushes {pushes(log)}")


def repair(host, label, move, deletes):
    """Step 2: move past the stray draft, then `deletes` Deletes in one turn."""
    log = run([step(op("adjust", n=move), then=300)])
    yield (label, f"adjust {move}", f"field {truth_row(host)}", f"pushes {pushes(log)}", "")
    log = run([step(op("delete", n=deletes), then=300), step(op("sample", label="after"), then=0)])
    yield (label, f"{deletes} Deletes", f"field {truth_row(host)}", copy(log), f"pushes {pushes(log)}")
    log = run(NUDGE)
    yield (label, "last nudge", f"field {truth_row(host)}", f"pushes {pushes(log)}", "")


def group_r4(host):
    starts = [("end", "Hi ", 3), ("middle", "Hi there", 3)]
    starts = [s for s in starts if s[0] in os.environ.get("DRAFT_PROBE_STARTS", "end").split(",")]
    rewrites = host.field in ("controlled", "uppercase")
    host.open("Hi ", 3)
    for start, text, cursor in starts:
        for unmark in (False, True):
            if not fresh(host, text, cursor):
                yield (start, "not measured: the field did not reset")
                break
            row = swap_and_nudge(host, f"{start} step 1" + (" with unmarkText" if unmark else ""), "abc", ["XYZ"], unmark)
            yield row
            if rewrites:
                yield from repair(host, f"{start} step 2", 3, 3)
            if row[3] == "unchanged":
                break
        if fresh(host, text, cursor):
            yield swap_and_nudge(host, f"{start} step 3", "abc", ["abc", "k"])
            if rewrites:
                yield from repair(host, f"{start} step 3 repair", 3, 3)
    if host.kind == "safari" and host.field == "controlled":
        for move in (7, 9, 10):
            if not fresh(host, "Hi ", 3):
                continue
            yield swap_and_nudge(host, f"step 4 move {move}", TAMIL, ["XYZ"])
            log = run([step(op("adjust", n=move), then=300)])
            yield (f"step 4 move {move}", "after move", f"field {truth_row(host)}", f"pushes {pushes(log)}", "")
            for k in range(1, 11):
                run([step(op("delete", n=1), then=250)])
                yield (f"step 4 move {move}", f"Delete {k}", f"field {truth_row(host)}", "", "")
        if os.environ.get("DRAFT_PROBE_LONG") and fresh(host, "Hi ", 3):
            yield swap_and_nudge(host, "step 5", LONG_RAW, ["XYZ"])
            yield from repair(host, "step 5", len(LONG_RAW), len(LONG_RAW))


GROUPS = {"R4": group_r4}
