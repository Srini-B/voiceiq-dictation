"""Round 3 groups for probe.py: CANARY (does a one-space marked canary
predict whether today's swap doubles), WAIT (the waiting nudge and the
stranded caret), COPY (does the keyboard's copy track the host through
Deletes) and CONTEXT (how much context a host pushes)."""
import os
import plistlib
import time

import probe
from probe import RAW, WRITTEN, LONG_RAW, op, run, step
from swap import split_truth


def keyboard_log(since_lines=0):
    """The keyboard's own Session log lines (`KeyboardLog.note`)."""
    group = probe.sh("xcrun", "simctl", "get_app_container", probe.udid(), probe.APP_ID, probe.GROUP)
    path = os.path.join(group, "Library", "Preferences", "group.io.blue.voiceiq.plist")
    try:
        with open(path, "rb") as handle:
            return plistlib.load(handle).get("bridge.keyboardLog", [])
    except (OSError, plistlib.InvalidFileException):
        return []


def truth_row(host, at=None):
    t = host.truth(at or time.time())
    if not t:
        return "no reading"
    marked = "composing" if t.get("composing") else t.get("marked")
    return f"{t['text']!r} sel={t.get('selected')} marked={marked}"


def pushes(log):
    return [f"{(e.get('fields') or {}).get('contextBeforeInput', '')!r}|{(e.get('fields') or {}).get('contextAfterInput', '')!r}"
            for e in log if e.get("event") == "hostState"]


def squash(text):
    return "".join(text.split()).lower()


def group_canary(host):
    for start, text, cursor in [("end", "Hi ", 3), ("middle", "Hi there", 3)]:
        host.open(text, cursor)
        if not host.reset(text, cursor):
            yield (start, "not measured: the field did not reset")
            continue
        before = host.truth(time.time())
        canary = [step(op("setMarked", text=" "), then=300), step(op("setMarked", text=""), then=600)]
        # DRAFT_PROBE_CANARY_END=unmark adds unmarkText alone in a third turn.
        if os.environ.get("DRAFT_PROBE_CANARY_END") == "unmark":
            canary.append(step(op("unmark"), then=600))
        canary.append(step(op("sample", label="after canary"), then=0))
        seen = run(canary)
        after = host.truth(time.time())
        for e in seen:
            if e.get("event") == "sample" or e.get("event") == "hostState" or e.get("event", "").endswith("Change"):
                f = e.get("fields") or {}
                yield (start, f"keyboard {e.get('event')} {e.get('label', '')}",
                       f"before={e.get('before', f.get('contextBeforeInput'))!r} after={e.get('after', f.get('contextAfterInput'))!r}",
                       f"marked={e.get('markedText', f.get('markedText'))!r}", "")
        state = lambda e: (e["text"], e.get("selected"), bool(e.get("composing")) or e.get("marked") is not None) if e else None
        same = state(before) == state(after)
        yield (start, "canary", "field exactly as it was" if same else "CHANGED",
               f"before {truth_row(host, before['_at'] if before else None)}", f"after {truth_row(host)}")
        log = [] if os.environ.get("DRAFT_PROBE_CANARY_NUDGE") == "0" else \
            run([step(op("sync", text="nudge", label="canary"), then=400)], timeoutMs=600)
        sync = [e for e in log if e.get("proto") == "sync"]
        now = host.truth(time.time())
        if sync and sync[0].get("answered"):
            b, a = split_truth(now) if now else ("?", "?")
            ok = sync[0].get("before") == b and (sync[0].get("after") or "") == a
            yield (start, "nudge", f"pushed {sync[0].get('before')!r}|{sync[0].get('after')!r}",
                   "equals the field" if ok else "DIFFERS from the field", f"field {truth_row(host)}")
        else:
            yield (start, "nudge", "no push", "", f"field {truth_row(host)}")
        seen = set(keyboard_log())
        sp = " " if start == "middle" else ""
        run([step(op("idle"), op("pReset"), then=200), step(op("draft", id="d1", text=RAW + sp), then=1000),
             step(op("written", id="d1", text=WRITTEN + sp), then=1500), step(op("idle"), then=400)], timeout=30)
        final = host.truth(time.time())
        got = final["text"] if final else ""
        expected = text[:cursor] + WRITTEN + sp + text[cursor:]
        verdict = "pass" if got == expected else "pass (spacing only)" if squash(got) == squash(expected) else \
            "doubled" if squash(RAW) in squash(got) and squash(WRITTEN) in squash(got) else "other"
        notes = [l.split("] ", 1)[-1] for l in keyboard_log() if l not in seen and ("draft" in l or "written" in l)]
        yield (start, "S", verdict, repr(got), " / ".join(notes)[:400])


def raw_steps(host, label, setup):
    """Runs `setup`, then -1, +1 and a second +1, each in its own turn 400 ms
    apart, with every push and the field after each move."""
    log = run(setup + [step(op("sample", label="pre"), then=0),
                       step(op("adjust", n=-1), then=400), step(op("sample", label="after -1"), then=0),
                       step(op("adjust", n=1), then=400), step(op("sample", label="after +1"), then=0),
                       step(op("adjust", n=1), then=400), step(op("sample", label="after 2nd +1"), then=0)])
    for e in log:
        if e.get("event") == "hostState":
            f = e.get("fields") or {}
            yield (label, f"push at {e['ms']} ms", f"{f.get('contextBeforeInput', '')[-30:]!r}|{f.get('contextAfterInput', '')!r}", "", "")
        if e.get("event") == "sample":
            yield (label, e.get("label"), f"copy {(e.get('before') or '')[-30:]!r}|{e.get('after')!r}",
                   f"field {truth_row(host, e['_at'] + 0.15)}", "")


def group_wait(host):
    # (a) The host moves the caret to the start; the copy still shows text before it.
    host.open("Hi abc", 6)
    if host.reset("Hi abc", 6):
        host.act("caretStart")
        time.sleep(1.0)
        pre = truth_row(host)
        log = run([step(op("sync", text="wait", label="wait"), then=400)], timeoutMs=600)
        for e in log:
            if e.get("proto") in ("firstPush", "sync"):
                yield ("caret to start", e["proto"], f"{e.get('before')!r}|{e.get('after')!r}",
                       f"moved={e.get('moved')} {e.get('note', '')}", "")
        yield ("caret to start", "field", f"before the sync {pre}", f"after {truth_row(host)}", "")
    # (b) The stranded caret.
    cases = [("after Deletes", "Hi ", 3, [step(op("insert", text="so this is what i said"), then=400), step(op("delete", n=6), then=400)]),
             ("typed with a trailing space", "", 0, [step(op("insert", text="Hi so this is what "), then=400)]),
             ("set by the host", "Hi so this is what ", 19, []),
             ("after Deletes, no trailing space", "Hi ", 3, [step(op("insert", text="so this is what i said"), then=400), step(op("delete", n=5), then=400)])]
    for label, text, cursor, setup in cases:
        if not host.reset(text, cursor):
            yield (label, "not measured: the field did not reset", "", "", "")
            continue
        yield from raw_steps(host, label, setup)
    # The waiting nudge after Deletes.
    if host.reset("Hi ", 3):
        log = run([step(op("insert", text="so this is what i said"), then=400), step(op("delete", n=6), then=400),
                   step(op("sync", text="wait", label="wait"), then=400)], timeoutMs=600)
        for e in log:
            if e.get("proto") in ("firstPush", "sync"):
                yield ("wait nudge after Deletes", e["proto"], f"{e.get('before')!r}|{e.get('after')!r}",
                       f"moved={e.get('moved')} {e.get('note', '')}", f"field {truth_row(host, e['_at'] + 0.2)}")


def group_copy(host):
    texts = [("tamil+wave", "வணக்கம் 👋"), ("family", "👨‍👩‍👧‍👦"), ("300 chars", LONG_RAW)]
    host.open("Hi ", 3)
    for label, text in texts:
        if not host.reset("Hi ", 3):
            yield (label, "not measured: the field did not reset", "", "")
            continue
        n = len(text) + 4
        log = run([step(op("insert", text=text), then=400), step(op("sync", text="wait", label="wait"), then=300)]
                  + [s for k in range(n) for s in [step(op("delete", n=1), op("sample", label=str(k + 1)), then=150)]],
                  timeoutMs=600, timeout=120)
        first_diff, empty_at = None, None
        for e in log:
            if e.get("event") != "sample":
                continue
            k = int(e["label"])
            truth = host.truth(e["_at"] + 0.13)
            field = split_truth(truth)[0] if truth else None
            copy = e.get("before") or ""
            if empty_at is None and copy == "":
                empty_at = (k, len(field or ""))
            if first_diff is None and field is not None and copy != field and not (len(copy) >= 32 and field.endswith(copy)):
                first_diff = (k, copy[-20:], field[-20:])
        yield (label, f"{n} Deletes", f"first disagreement: {first_diff}" if first_diff else "copy agreed after every Delete",
               f"copy empty from Delete {empty_at[0]}, field then {empty_at[1]} characters before the cursor" if empty_at else "copy never empty")


def group_context(host):
    before = (LONG_RAW + " ") * 4
    before = before[:1000]
    after = ("and the rest of the note follows here " * 6)[:200]
    host.open("Hi ", 3)
    if not host.reset(before + after, 1000):
        yield ("not measured: the field did not reset", "", "")
        return
    log = run([step(op("sample", label="copy"), then=0), step(op("sync", text="wait", label="wait"), then=300),
               step(op("sample", label="copy after sync"), then=0)], timeoutMs=600)
    for e in log:
        if e.get("event") == "hostState":
            f = e.get("fields") or {}
            yield ("push", f"before {len(f.get('contextBeforeInput', ''))} chars", f"after {len(f.get('contextAfterInput', ''))} chars")
        if e.get("event") == "sample":
            yield (e["label"], f"before {len(e.get('before') or '')} chars", f"after {len(e.get('after') or '')} chars")


GROUPS = {"CANARY": group_canary, "WAIT": group_wait, "COPY": group_copy, "CONTEXT": group_context}
