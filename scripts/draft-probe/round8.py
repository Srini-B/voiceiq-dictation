#!/usr/bin/env python3
"""Round 8: can the keyboard confirm its copy of the field before it types a
draft? A nudge (one move, then the move back, each `adjustTextPosition`
alone in a run-loop turn) and every report the host sends after each move,
against the field's ground truth (zoo.jsonl, the page log).

    round8.py nudge HOST CASE RUNS [ORDER] [WAIT_MS]
        CASE end|middle|start|empty (`Hi there` with the caret at 8, 3, 0;
        an empty field). ORDER -+ (default: -1 then +1) or +-. Each run opens
        the field again, so a caret a page script sets on focus is in place.
    round8.py script HOST HOW RUNS
        Question 5: the field opened at `Hi there|` 3 and confirmed by a
        nudge, then the page or app edits it: HOW reset (text `Ok yes there`,
        caret 2), rewrite (the page sets its value to itself) or caretStart.
        Run with DRAFT_PROBE_RESET_SYNC=none, or the reset's own nudge hides
        the stale copy.
    round8.py summary FILE
        Per host, case and order: stale copies, reports, medians and maxima.

A report is a push of the host's document state (`hostState`, at its
arrival) or a `textDidChange`/`selectionDidChange` with the proxy's
readings inside it; ms count from the move's op. A report shows the true
caret when its before|after matches the truth moved by the nudge so far,
exactly or as a window (a suffix of the true before, a prefix of the true
after, not both empty). Rows go to $DRAFT_ROUND8_OUT as JSON lines.
"""
import json
import os
import statistics
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe  # noqa: E402
from probe import Host, op, run, step  # noqa: E402

CASES = {"end": ("Hi there", 8), "middle": ("Hi there", 3), "start": ("Hi there", 0), "empty": ("", 0)}
OUT = os.environ.get("DRAFT_ROUND8_OUT")


def matches(before, after, text, caret):
    """`exact`, `window` or None: does before|after show `text` cut at `caret`?"""
    # An empty field reads as nil|nil; an empty side reads as nil.
    before, after = before or "", after or ""
    want_before, want_after = text[:caret], text[caret:]
    if (before, after) == (want_before, want_after):
        return "exact"
    if (before or after) and want_before.endswith(before) and want_after.startswith(after):
        return "window"
    return None


def truth_now(host, fallback_caret):
    t = host.truth(time.time())
    if not t:
        return None, None
    caret = (t.get("selected") or [fallback_caret])[0]
    return t["text"], caret


def reports(log, start_ms, end_ms):
    """Each report between two ops, with its ms from the first."""
    found = []
    for e in log:
        if e.get("event") == "hostState":
            at = e.get("arrivedMs", e["ms"])
            f = e.get("fields") or {}
            before, after = f.get("contextBeforeInput"), f.get("contextAfterInput")
        elif e.get("event") in ("textDidChange", "selectionDidChange"):
            at, before, after = e["ms"], e.get("before"), e.get("after")
        else:
            continue
        if start_ms <= at < end_ms:
            found.append(dict(kind="push" if e["event"] == "hostState" else e["event"].replace("DidChange", ""),
                              ms=at - start_ms, before=before, after=after))
    return found


def measure(host, text, caret, order, wait):
    """The nudge from a field whose truth is `text` with the caret at `caret`."""
    moves = [-1, 1] if order == "-+" else [1, -1]
    log = run([step(op("sample", label="pre"), then=50),
               step(op("adjust", n=moves[0]), then=wait), step(op("sample", label="mid"), then=0),
               step(op("adjust", n=moves[1]), then=wait), step(op("sample", label="post"), then=0)],
              timeout=60)
    samples = {e["label"]: e for e in log if e.get("event") == "sample"}
    adjusts = [e for e in log if e.get("event") == "op" and e.get("op") == "adjust"]
    end = max((e["ms"] for e in log), default=0) + 1
    row_moves, at = [], caret
    for index, move in enumerate(moves):
        at = min(max(at + move, 0), len(text))
        start = adjusts[index]["ms"] if index < len(adjusts) else end
        stop = adjusts[index + 1]["ms"] if index + 1 < len(adjusts) else end
        seen = reports(log, start, stop)
        for r in seen:
            r["shows"] = matches(r["before"], r["after"], text, at)
        true_ms = [r["ms"] for r in seen if r["shows"]]
        push_ms = [r["ms"] for r in seen if r["kind"] == "push"]
        row_moves.append(dict(n=move, expect=f"{text[:at]}|{text[at:]}", reports=seen,
                              first_report_ms=min((r["ms"] for r in seen), default=None),
                              first_push_ms=min(push_ms, default=None),
                              first_true_ms=min(true_ms, default=None)))
    pre, post = samples.get("pre", {}), samples.get("post", {})
    # The field's own caret while the nudge ran, in ms from the first move.
    field = []
    if host.kind != "app" and adjusts:
        zero = adjusts[0]["at"]
        for e in host.history(pre.get("at", zero) - 0.05):
            entry = (round((e["_at"] - zero) * 1000), e["text"], (e.get("selected") or [None])[0])
            if not field or field[-1][1:] != entry[1:]:
                field.append(entry)
    return dict(field=field, copy_pre=f"{pre.get('before')}|{pre.get('after')}",
                pre_fresh=bool(matches(pre.get("before"), pre.get("after"), text, caret)),
                moves=row_moves,
                copy_post=f"{post.get('before')}|{post.get('after')}",
                post_fresh=bool(matches(post.get("before"), post.get("after"), text, at)))


def emit(row):
    def shown(m):
        rs = "; ".join(f"{r['ms']}ms {r['kind']} {r['before']!r}|{r['after']!r}{' TRUE' if r['shows'] else ''}"
                       for r in m["reports"]) or "no report"
        return f"{m['n']:+d} (true {m['expect']!r}): {rs}"
    print(" | ".join([row["host"], row["case"], f"run {row['run']}", row.get("order", ""),
                      f"truth {row['truth']!r}@{row['caret']}", f"copy {row['copy_pre']!r}"
                      + ("" if row["pre_fresh"] else " STALE"),
                      *[shown(m) for m in row["moves"]],
                      f"after {row['copy_post']!r}" + ("" if row["post_fresh"] else " STALE"),
                      "field " + ", ".join(f"{ms}ms @{c}" for ms, _, c in row.get("field", [])),
                      f"field after {row.get('truth_after')!r}"]), flush=True)
    if OUT:
        with open(OUT, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")


def nudge(spec, case, runs, order="-+", wait=1000):
    host = Host(spec)
    text, caret = CASES[case]
    for number in range(1, runs + 1):
        try:
            host.open(text, caret)
        except RuntimeError as error:
            print(f"{spec} | {case} | run {number} | not measured: {error}", flush=True)
            continue
        time.sleep(0.5)
        truth, at = truth_now(host, caret)
        if truth is None:
            truth, at = text, caret
        row = dict(host=spec, case=case, run=number, order=order, truth=truth, caret=at,
                   reset_sync=os.environ.get("DRAFT_PROBE_RESET_SYNC", "nudge"))
        try:
            row.update(measure(host, truth, at, order, wait))
        except RuntimeError as error:
            print(f"{spec} | {case} | run {number} | not measured: {error}", flush=True)
            continue
        row["truth_after"] = "%s@%s" % truth_now(host, at)
        emit(row)


def script(spec, how, runs):
    host = Host(spec)
    for number in range(1, runs + 1):
        try:
            host.open("Hi there", 3)
        except RuntimeError as error:
            print(f"{spec} | {how} | run {number} | not measured: {error}", flush=True)
            continue
        time.sleep(0.5)
        # Confirm the copy first, so a stale copy afterwards is the script's.
        run([step(op("adjust", n=-1), then=400), step(op("adjust", n=1), then=400)])
        confirmed = run([step(op("sample", label="confirmed"), then=0)])
        confirmed = next((e for e in confirmed if e.get("event") == "sample"), {})
        if how == "reset":
            if not host.reset("Ok yes there", 2):
                print(f"{spec} | {how} | run {number} | not measured: the field did not reset", flush=True)
                continue
        else:
            host.act(how)
            time.sleep(1.0)
        truth, at = truth_now(host, None)
        row = dict(host=spec, case=f"script {how}", run=number, order="-+", truth=truth, caret=at,
                   confirmed=f"{confirmed.get('before')}|{confirmed.get('after')}",
                   reset_sync=os.environ.get("DRAFT_PROBE_RESET_SYNC", "nudge"))
        row.update(measure(host, truth, at, "-+", 1000))
        row["truth_after"] = "%s@%s" % truth_now(host, at)
        emit(row)


def stats(values):
    values = [v for v in values if v is not None]
    if not values:
        return "none"
    return f"median {statistics.median(values):g} max {max(values)} (n={len(values)})"


def rescore(row):
    """Scores a stored row again from its readings, so a fix to `matches`
    applies to rows already measured."""
    def side(value):
        return None if value == "None" else value
    text, caret = row["truth"], row["caret"]
    row["pre_fresh"] = bool(matches(*map(side, row["copy_pre"].split("|", 1)), text, caret))
    for move in row["moves"]:
        before, after = move["expect"].split("|", 1)
        for r in move["reports"]:
            r["shows"] = matches(r["before"], r["after"], before + after, len(before))
        move["first_true_ms"] = min((r["ms"] for r in move["reports"] if r["shows"]), default=None)
    end = len(row["moves"][-1]["expect"].split("|", 1)[0])
    row["post_fresh"] = bool(matches(*map(side, row["copy_post"].split("|", 1)), text, end))
    return row


def summary(path):
    rows = [rescore(json.loads(line)) for line in open(path, encoding="utf-8")]
    groups = {}
    for row in rows:
        groups.setdefault((row["host"], row["case"], row.get("order", "-+")), []).append(row)
    for (host, case, order), group in groups.items():
        parts = [host, case, order, f"runs {len(group)}",
                 f"stale before {sum(not r['pre_fresh'] for r in group)}",
                 f"stale after {sum(not r['post_fresh'] for r in group)}"]
        for index in range(2):
            moves = [r["moves"][index] for r in group]
            parts.append(f"{moves[0]['n']:+d}: any report {sum(bool(m['reports']) for m in moves)}, "
                         f"push {stats([m['first_push_ms'] for m in moves])}, "
                         f"true caret {sum(m['first_true_ms'] is not None for m in moves)} "
                         f"{stats([m['first_true_ms'] for m in moves])}")
        print(" | ".join(parts))


if __name__ == "__main__":
    command, *args = sys.argv[1:] or [""]
    if command == "nudge":
        nudge(args[0], args[1], int(args[2]), *(args[3:4] or ["-+"]), *([int(a) for a in args[4:5]]))
    elif command == "script":
        script(args[0], args[1], int(args[2]))
    elif command == "summary":
        summary(args[0])
    else:
        raise SystemExit(__doc__)
