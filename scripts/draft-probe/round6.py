"""Round 6 groups for probe.py, run with DRAFT_PROBE_RESET_SYNC=none and
DRAFT_PROBE_PATHS=markedText,documentContextBeforeInput:
REFUSAL (is a refused insert visible without a nudge) and
RECOVER (setMarkedText(""), unmarkText, then the nudge)."""
from probe import op, run, step
from round3 import truth_row
from round4 import NUDGE, fresh, pushes

STARTS = [("end", "Hi ", 3), ("middle", "Hi there", 3)]


def pushes_full(log):
    return "; ".join(
        f"{e['ms']}ms before={(e.get('fields') or {}).get('contextBeforeInput')!r} "
        f"marked={(e.get('fields') or {}).get('markedText')!r} after={(e.get('fields') or {}).get('contextAfterInput')!r}"
        for e in log if e.get("event") == "hostState") or "no push"


def refused_insert(host, text, cursor):
    """The swap, then 400 ms with no call; returns the log of that turn."""
    if not fresh(host, text, cursor):
        return None
    run([step(op("setMarked", text="abc"), then=500)])
    return run([step(op("insert", text="XYZ"), then=400), step(op("sample", label="400ms"), then=0)])


def group_refusal(host):
    host.open("Hi ", 3)
    for start, text, cursor in STARTS:
        log = refused_insert(host, text, cursor)
        if log is None:
            yield (start, "not measured: the field did not reset", "", "")
            continue
        s = [e for e in log if e.get("event") == "sample"]
        private = s[-1].get("private", {}) if s else {}
        yield (start, f"field {truth_row(host)}", f"pushes within 400 ms: {pushes_full(log)}",
               f"at 400 ms private markedText={private.get('markedText')!r} "
               f"documentContextBeforeInput={private.get('documentContextBeforeInput')!r}")


def group_recover(host):
    host.open("Hi ", 3)
    for start, text, cursor in STARTS:
        if refused_insert(host, text, cursor) is None:
            yield (start, "not measured: the field did not reset", "")
            continue
        yield (start, "after the refused insert", f"field {truth_row(host)}")
        run([step(op("setMarked", text=""), then=300)])
        yield (start, 'setMarkedText("")', f"field {truth_row(host)}")
        run([step(op("unmark"), then=300)])
        yield (start, "unmarkText", f"field {truth_row(host)}")
        log = run(NUDGE)
        yield (start, "nudge", f"field {truth_row(host)}", f"pushes {pushes(log)}")


GROUPS = {"REFUSAL": group_refusal, "RECOVER": group_recover}
