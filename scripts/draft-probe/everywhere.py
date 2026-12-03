#!/usr/bin/env python3
"""Drafts everywhere: whole dictations through the keyboard's draft, swap
and check (`DraftCheck`), judged on the field's own text.

    everywhere.py HOST [HOST ...]    one table row per host and case
    everywhere.py --cases a,b HOST   only those cases
    everywhere.py --places           the place memory across input sessions

HOST as in probe.py. Needs the Simulator from `probe.py setup` and a Debug
build with the probe. The probe plays the app's part (`draft`, then
`written`); the keyboard's own code types the draft, swaps it, checks the
field, repairs it and learns the place. Expected text comes from the inputs
only: the start text and the pieces that should be in the field, each
fitted where the cursor is by the keyboard's own rule (`fit.swift`, built
from `SurroundingText`), compared exactly. A row fails when the field text
differs; `lost` or `twice` says which piece.
"""
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe  # noqa: E402
from probe import op, run, squash, step  # noqa: E402

RAW = "so this is what i said"
WRITTEN = "So this is what I wrote."
LONG_RAW = " ".join(f"word{n}" for n in range(1, 200))[:600].rsplit(" ", 1)[0]
LONG_WRITTEN = "We should move the launch to Thursday."
EMOJI_RAW = "see you there waving"
EMOJI_WRITTEN = "See you there 👋"
MARK = "¦"


HERE = os.path.dirname(os.path.abspath(__file__))
FIT = os.path.join(os.environ.get("TMPDIR", "/tmp"), "voiceiq-draft-probe", "fit")


def fit(before, text, after):
    """`text` as the keyboard fits it between `before` and `after`."""
    if not os.path.exists(FIT):
        bridge = os.path.join(HERE, "..", "..", "VoiceIQCore", "Sources", "Bridge")
        os.makedirs(os.path.dirname(FIT), exist_ok=True)
        subprocess.run(["swiftc", "-parse-as-library", "-o", FIT, os.path.join(HERE, "fit.swift"),
                        os.path.join(bridge, "SurroundingText.swift"), os.path.join(bridge, "FieldLayout.swift")],
                       check=True, capture_output=True)
    return subprocess.run([FIT, before, text, after], check=True, capture_output=True, text=True).stdout


def expect(text, cursor, pieces):
    """The field text the pieces should leave, and the cursor after them in
    UTF-16 units: each `(kind, text)` goes in at the cursor, fitted (`fit`)
    or as typed (`key`)."""
    before, after = text[:cursor], text[cursor:]
    for kind, piece in pieces:
        before += fit(before, piece, after) if kind == "fit" else piece
    return before + after, len(before.encode("utf-16-le")) // 2


def shown(text):
    """A text for the table, with its ends visible: in backticks, each
    trailing space as `·`, line breaks as `⏎`."""
    if text is None:
        return ""
    body = text.rstrip(" ")
    return "`" + (body + "·" * (len(text) - len(body))).replace("\n", "⏎") + "`"


def dictation(name, raw, written, delay_ms=900):
    return [step(op("draft", id=name, text=raw), then=delay_ms),
            step(op("written", id=name, text=written), then=1800)]


# name: (start text, cursor, steps, pieces expected between start[:cursor] and start[cursor:])
CASES = {
    "empty": ("", 0, dictation("d1", RAW, WRITTEN), [("fit", WRITTEN)]),
    "end": ("Hi there. ", 10, dictation("d1", RAW, WRITTEN), [("fit", WRITTEN)]),
    "middle": ("Hi there", 3, dictation("d1", RAW, WRITTEN), [("fit", WRITTEN)]),
    "twice": ("Hi ", 3, dictation("d1", RAW, WRITTEN) + dictation("d2", "and again", "And again."),
              [("fit", WRITTEN), ("fit", "And again.")]),
    # A letter typed while the draft is up: the draft stays as heard, the
    # letter goes after it, and the written text that comes later does not.
    "key": ("Hi ", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("key", text="k"), then=600),
                       step(op("written", id="d1", text=WRITTEN), then=1800)],
            [("fit", RAW), ("key", "k")]),
    "long": ("Hi ", 3, dictation("d1", LONG_RAW, LONG_WRITTEN), [("fit", LONG_WRITTEN)]),
    "emoji": ("Hi ", 3, dictation("d1", EMOJI_RAW, EMOJI_WRITTEN), [("fit", EMOJI_WRITTEN)]),
    # Mid-text: a nudge whose -1 a native field ignores after an emoji would
    # leave the cursor one ahead.
    "emoji-middle": ("Hi there", 3, dictation("d1", EMOJI_RAW, EMOJI_WRITTEN), [("fit", EMOJI_WRITTEN)]),
    # The written text never comes: the draft stays as heard (`unmarkText`
    # and the check's nudge right after it), then a letter goes in after it.
    "kept": ("Hi there", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("idle"), then=1500),
                             step(op("key", text="k"), then=800)], [("fit", RAW), ("key", "k")]),
    # A dictation in a third input session, after one in each of two
    # earlier sessions (`run_learned`): where both failed, no draft.
    "learned": ("Hi ", 3, dictation("d3", RAW, WRITTEN), [("fit", WRITTEN)]),
    # The keyboard is gone after the dismiss, so the probe sends nothing
    # more; the written text would go to Paste last.
    "dismiss": ("Hi ", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("dismiss"), then=1500)],
                [("fit", RAW)]),
}


# Zoo fields that refuse every insert: the refusing delegate, and the field
# whose length limit the start text already fills.
REFUSES_ALL = {"zoo:refusing", "zoo:limited"}


def pieces_taken(host, name, text, pieces):
    """The pieces a refusing zoo field takes. A draft kept as heard stays
    (marked text never asks the delegate); every insert is refused by the
    refusing field, and by the limited one when the field would pass 12
    UTF-16 units."""
    taken, length = [], len(text.encode("utf-16-le")) // 2
    for kind, piece in pieces:
        if kind == "fit" and name in ("kept", "dismiss"):
            taken.append((kind, piece))
            length += 99
        elif kind == "key" and host.field == "limited" and length + len(piece.encode("utf-16-le")) // 2 <= 12:
            taken.append((kind, piece))
            length += len(piece.encode("utf-16-le")) // 2
    return taken


def page_report(host, timeout=4.0):
    """The page's value, read once after the check ended: the entry the page
    logs on request. The per-event log can arrive out of order (one fetch
    per input event), so its last entry may be stale."""
    asked = time.time()
    host.act("report")
    while time.time() - asked < timeout:
        reports = [e for e in host.truth(None) or [] if e.get("reason") == "report" and e["_at"] >= asked]
        if reports:
            return reports[-1]
        time.sleep(0.2)
    return None


def drafts_shown(log):
    """Dictation ids whose draft the keyboard marked in the field."""
    marked = [e for e in log if e.get("event") == "write" and "setMarkedText" in e.get("call", "")
              and e.get("argument") and "DraftProbe" not in " ".join(e.get("from", []))]
    return len(marked)


def run_case(host, name):
    text, cursor, steps, pieces = CASES[name]
    host.open(text, cursor)
    run([step(op("forgetPlaces"), op("pReset"), then=200)])
    if name == "learned":
        for session in ("s1", "s2"):
            run(dictation(session, RAW, WRITTEN) + [step(op("idle"), then=800)], timeout=120)
            host.open(text, cursor)
    if name == "dismiss":
        try:
            log = run(steps, timeout=20)
        except RuntimeError:
            log = []
    else:
        log = run(steps + [step(op("idle"), then=800), step(op("sample", label="end"))], timeout=120)
    time.sleep(0.5)
    if host.kind in ("safari", "zooweb"):
        final = page_report(host)
    else:
        final = host.truth(time.time())
    got = final["text"] if final else None
    refuses = f"{host.kind}:{host.field}" in REFUSES_ALL
    # Nothing can go in a refusing field: it must end as it started, and the
    # written text waits in Paste last.
    expected, at = expect(text, cursor, pieces_taken(host, name, text, pieces) if refuses else pieces)
    if host.field == "uppercase":
        expected = expected.upper()
    checks = [e for e in log if e.get("event") == "check"]
    declined = [e for e in log if e.get("event") == "declined"]
    notes = []
    if got is None:
        return dict(case=name, expected=shown(expected), got="no reading", result="not run",
                    draft="?", notes="the field could not be read")
    for _, piece in (pieces_taken(host, name, text, pieces) if refuses else pieces):
        found = squash(got).count(squash(piece))
        if found > 1:
            notes.append(f"{piece[:20]!r} twice")
        if found == 0:
            notes.append(f"{piece[:20]!r} lost")
    ok = got == expected
    if final.get("marked") not in (None, "not readable") and final.get("composing") is not True:
        notes.append(f"marked {final.get('marked')}")
        ok = False
    caret = (final.get("selected") or [None])[0]
    if caret is None and host.kind == "app":
        # A system app's field shows no selection: type a marker at the
        # cursor and find it.
        run([step(op("insert", text=MARK), then=800)])
        marked = host.truth(time.time())
        found = marked["text"].find(MARK) if marked else -1
        caret = len(marked["text"][:found].encode("utf-16-le")) // 2 if found >= 0 else None
    caret_ok = None if caret is None else caret == at
    if caret_ok is False:
        notes.append(f"cursor at {caret}, expected {at}")
    return dict(case=name, expected=shown(expected), got=shown(got),
                result="pass" if ok and caret_ok is not False else "FAIL",
                caret="not read" if caret is None else ("right" if caret_ok else "displaced"),
                draft=drafts_shown(log), notes="; ".join(notes),
                notice="; ".join(e.get("text", "") for e in log if e.get("event") == "notice"),
                checks=[(c.get("outcome"), c.get("tookMs")) for c in checks],
                declined=[(d.get("reason"), d.get("afterOfferMs")) for d in declined],
                refusalMs=[refusal_push(c.get("trace") or "") for c in checks if "clearMarked" in (c.get("trace") or "")],
                traces=[c.get("trace") for c in checks])


def refusal_push(trace):
    """When the host's push came after the insert a field refused: the
    first push in the check's trace, in ms from the check's start."""
    for entry in trace.split(", "):
        if " push " in entry:
            return int(entry.split("ms")[0])
    return None


# The place memory across input sessions (`DraftPlaces`): each step opens
# its page again, which starts a new input session. Every page field of a
# browser is one place, so the plain textarea's clean swap ends the skipping
# the script-rewritten field earned.
PLACE_RUNS = {
    # Failures first. A skipped place types no draft, so the textarea cannot
    # swap cleanly either: the gap in docs/IOS.md, for a day.
    "failures first": [
        ("safari:controlled", "session 1 fails and repairs", True),
        ("safari:controlled", "session 2 gets a draft and fails again", True),
        ("safari:controlled", "session 3 gets no draft", False),
        ("safari:textarea", "the plain textarea, same place, gets no draft", False),
        ("safari:controlled", "session 5 gets no draft", False),
    ],
    # A clean swap first: a place with a clean swap on record never skips,
    # so each failing session gets one draft, repaired.
    "clean first": [
        ("safari:textarea", "a clean swap in the plain textarea", True),
        ("safari:controlled", "session 2 fails and repairs", True),
        ("safari:controlled", "session 3 gets a draft and fails again", True),
        ("safari:controlled", "session 4 still gets a draft", True),
    ],
}


def places():
    rows = []
    for name, steps in PLACE_RUNS.items():
        rows += place_run(name, steps)
    return rows


def place_run(name, steps):
    run([step(op("forgetPlaces"), op("pReset"), then=200)])
    rows = []
    for number, (spec, what, wants_draft) in enumerate(steps, 1):
        host = probe.Host(spec)
        host.open("Hi ", 3)
        log = run(dictation(f"p{number}", RAW, WRITTEN) + [step(op("idle"), then=800)], timeout=120)
        final = page_report(host)
        expected, _ = expect("Hi ", 3, [("fit", WRITTEN)])
        got = final["text"] if final else None
        drafts = drafts_shown(log)
        notices = [e for e in log if e.get("event") == "notice"]
        ok = got == expected and (drafts > 0) == wants_draft
        rows.append(dict(host=spec, case=f"places, {name}, {number}: {what}", expected=shown(expected), got=shown(got),
                         result="pass" if ok else "FAIL", draft=drafts,
                         checks=[(e.get("outcome"), e.get("tookMs")) for e in log if e.get("event") == "check"],
                         declined=[(e.get("reason"), e.get("afterOfferMs")) for e in log if e.get("event") == "declined"],
                         notes="; ".join(e.get("text", "") for e in notices)))
    run([step(op("forgetPlaces"), then=200)])
    return rows


def main(args):
    if args == ["--places"]:
        out = os.environ.get("DRAFT_EVERYWHERE_OUT")
        for row in places():
            print(" | ".join(str(row.get(k, "")) for k in ("host", "case", "expected", "got", "result", "draft", "checks", "declined", "notes")), flush=True)
            if out:
                with open(out, "a", encoding="utf-8") as handle:
                    handle.write(json.dumps(row, ensure_ascii=False) + "\n")
        return
    cases = list(CASES)
    if args and args[0] == "--cases":
        cases = args[1].split(",")
        args = args[2:]
    out = os.environ.get("DRAFT_EVERYWHERE_OUT")
    for spec in args:
        host = probe.Host(spec)
        for name in cases:
            try:
                row = run_case(host, name)
            except RuntimeError as error:
                row = dict(case=name, result="not run", notes=str(error))
            row["host"] = spec
            line = " | ".join(str(row.get(k, "")) for k in
                              ("host", "case", "expected", "got", "result", "caret", "draft", "notice", "notes", "checks", "declined", "traces"))
            print(line, flush=True)
            if out:
                with open(out, "a", encoding="utf-8") as handle:
                    handle.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    main(sys.argv[1:])
