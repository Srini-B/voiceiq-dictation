#!/usr/bin/env python3
"""Drafts everywhere: whole dictations through the keyboard's draft, swap
and check (`DraftCheck`), judged on the field's own text.

    everywhere.py HOST [HOST ...]    one table row per host and case
    everywhere.py --cases a,b HOST   only those cases

HOST as in probe.py. Needs the Simulator from `probe.py setup` and a Debug
build with the probe. The probe plays the app's part (`draft`, then
`written`); the keyboard's own code types the draft, swaps it, checks the
field, repairs it and learns the place. Expected text comes from the inputs
only: the start text, and the pieces that should be in the field, compared
with whitespace and case squashed (`squash`), as group G does. A row fails
when that differs; `lost` or `twice` says which piece.
"""
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe  # noqa: E402
from probe import op, run, squash, step  # noqa: E402

RAW = "so this is what i said"
WRITTEN = "So this is what I wrote."
LONG_RAW = ("we should move the launch to thursday because the build is not ready and the team needs two more days " * 6)[:600].strip()
LONG_WRITTEN = "We should move the launch to Thursday."
EMOJI_RAW = "see you there waving"
EMOJI_WRITTEN = "See you there 👋"
MARK = "¦"


def dictation(name, raw, written, delay_ms=900):
    return [step(op("draft", id=name, text=raw), then=delay_ms),
            step(op("written", id=name, text=written), then=1800)]


# name: (start text, cursor, steps, pieces expected between start[:cursor] and start[cursor:])
CASES = {
    "empty": ("", 0, dictation("d1", RAW, WRITTEN), [WRITTEN]),
    "end": ("Hi there. ", 10, dictation("d1", RAW, WRITTEN), [WRITTEN]),
    "middle": ("Hi there", 3, dictation("d1", RAW, WRITTEN), [WRITTEN]),
    "twice": ("Hi ", 3, dictation("d1", RAW, WRITTEN) + dictation("d2", "and again", "And again."),
              [WRITTEN, "And again."]),
    "key": ("Hi ", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("key", text="k"), then=0),
                       step(op("backspace"), then=600), step(op("written", id="d1", text=WRITTEN), then=1800)],
            [RAW]),
    "long": ("Hi ", 3, dictation("d1", LONG_RAW, LONG_WRITTEN), [LONG_WRITTEN]),
    "emoji": ("Hi ", 3, dictation("d1", EMOJI_RAW, EMOJI_WRITTEN), [EMOJI_WRITTEN]),
    # Mid-text: a nudge whose -1 a native field ignores after an emoji would
    # leave the cursor one ahead.
    "emoji-middle": ("Hi there", 3, dictation("d1", EMOJI_RAW, EMOJI_WRITTEN), [EMOJI_WRITTEN]),
    # The written text never comes: the draft stays as heard (`unmarkText`
    # and the check's nudge right after it), then a key goes in after it.
    # Judged with whitespace removed, since the key joins the fitted gap.
    "kept": ("Hi there", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("idle"), then=1500),
                             step(op("key", text="k"), then=800)], [RAW + "k"]),
    # A dictation in a third input session, after one in each of two
    # earlier sessions (`run_learned`): where both failed, no draft.
    "learned": ("Hi ", 3, dictation("d3", RAW, WRITTEN), [WRITTEN]),
    # The keyboard is gone after the dismiss, so the probe sends nothing
    # more; the written text would go to Paste last.
    "dismiss": ("Hi ", 3, [step(op("draft", id="d1", text=RAW), then=800), step(op("dismiss"), then=1500)],
                [RAW]),
}


# Zoo fields that refuse every insert: the refusing delegate, and the field
# whose length limit the start text already fills.
REFUSES_ALL = {"zoo:refusing", "zoo:limited"}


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
        host.act("report")
        time.sleep(0.6)
    final = host.truth(time.time())
    got = final["text"] if final else None
    expected = text[:cursor] + " ".join(p.strip() for p in pieces) + " " + text[cursor:]
    if f"{host.kind}:{host.field}" in REFUSES_ALL:
        # Nothing can go in: the field must end as it started, and the
        # written text waits in Paste last.
        pieces, expected = [], text
    checks = [e for e in log if e.get("event") == "check"]
    declined = [e for e in log if e.get("event") == "declined"]
    notes = []
    if got is None:
        return dict(case=name, expected=expected, got="no reading", result="not run",
                    draft="?", notes="the field could not be read")
    for piece in pieces:
        found = squash(got).count(squash(piece))
        if found > 1:
            notes.append(f"{piece[:20]!r} twice")
        if found == 0:
            notes.append(f"{piece[:20]!r} lost")
    if RAW in got and not any(RAW in p for p in pieces):
        notes.append("transcript left in")
    ok = squash(got) == squash(expected)
    if name == "kept":
        ok = "".join(got.split()).lower() == "".join(expected.split()).lower()
        notes = [n for n in notes if "lost" not in n] if ok else notes
    if final.get("marked") not in (None, "not readable") and final.get("composing") is not True:
        notes.append(f"marked {final.get('marked')}")
        ok = False
    # The cursor belongs right before the start text's tail (UTF-16, as the
    # zoo's selected range and the page's selectionStart count).
    caret = (final.get("selected") or [None])[0]
    if caret is None and host.kind == "app":
        # A system app's field shows no selection: type a marker at the
        # cursor and find it.
        run([step(op("insert", text=MARK), then=800)])
        marked = host.truth(time.time())
        found = marked["text"].find(MARK) if marked else -1
        caret = len(marked["text"][:found].encode("utf-16-le")) // 2 if found >= 0 else None
    tail = text[cursor:].strip()
    where = got.rfind(tail) if tail else len(got)
    allowed = {len(got[:where].encode("utf-16-le")) // 2}
    if not tail:
        allowed.add(len(got.rstrip().encode("utf-16-le")) // 2)
    caret_ok = None if caret is None else caret in allowed
    if caret_ok is False:
        notes.append(f"cursor at {caret}, expected {sorted(allowed)}")
    return dict(case=name, expected=expected, got=got, result="pass" if ok and caret_ok is not False else "FAIL",
                caret="not read" if caret is None else ("right" if caret_ok else "displaced"),
                draft=drafts_shown(log), notes="; ".join(notes),
                checks=[(c.get("outcome"), c.get("tookMs")) for c in checks],
                declined=[(d.get("reason"), d.get("afterOfferMs")) for d in declined],
                traces=[c.get("trace") for c in checks])


def main(args):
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
                              ("host", "case", "expected", "got", "result", "caret", "draft", "notes", "checks", "declined", "traces"))
            print(line, flush=True)
            if out:
                with open(out, "a", encoding="utf-8") as handle:
                    handle.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    main(sys.argv[1:])
