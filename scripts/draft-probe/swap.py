"""Round 2 groups for probe.py: is a forced sync truthful (SYNC), and the
draft swaps S (today's), P (plain draft) and H (marked draft) in every
scenario. Run through `probe.py suite HOST SYNC S P H`."""
import os
import subprocess
import time

import probe

from probe import RAW, WRITTEN, LONG_RAW, LONG_WRITTEN, TAMIL_RAW, TAMIL_WRITTEN, op, run, step, tap


def split_truth(entry):
    """The field's text before and after its selection."""
    text = entry["text"]
    selected = entry.get("selected") or [len(text), 0]
    return text[:selected[0]], text[selected[0] + selected[1]:]


def agrees(reported, known):
    """Whether a pushed context agrees with the field (hosts push a window)."""
    reported = reported or ""
    if reported == known:
        return True
    if len(reported) > len(known):
        return reported.endswith(known)
    return len(reported) >= 32 and known.endswith(reported)


def agrees_after(reported, known):
    reported = reported or ""
    if reported == known:
        return True
    return len(reported) >= 32 and known.startswith(reported)


def sync_rows(host, label, log, acted=None):
    """One row per sync and per unprompted push: what the host pushed and
    whether it equals the field at that moment."""
    pushes = [e for e in log if e.get("event") == "hostState" and e.get("receiver") == "proxy"]
    syncs = [e for e in log if e.get("proto") == "sync"]
    for entry in syncs:
        if not entry.get("answered"):
            yield (label, f"sync {entry['why']}", f"no push within 1500 ms {entry.get('note', '')}", "", "")
            continue
        # The field before the sync began, right after it (a nudge moves the
        # cursor and back), and 400 ms later.
        began = entry["_at"] - (entry.get("latencyMs") or 0) / 1000 - 0.05
        start, truth, later = host.truth(began), host.truth(entry["_at"] + 0.2), host.truth(entry["_at"] + 0.6)
        before, after = split_truth(truth) if truth else ("?", "?")
        truthful = truth is not None and agrees(entry.get("before"), before) and agrees_after(entry.get("after"), after)
        state = lambda e: (e["text"], e.get("selected")) if e else None
        harm = "field unchanged" if state(start) == state(later) else \
            f"field changed from {start['text']!r} sel={start.get('selected')} to {later['text']!r} sel={later.get('selected')}" \
            if start and later else "no reading"
        yield (label, f"sync {entry['why']} ({entry.get('latencyMs', '?')} ms)",
               f"pushed before={entry.get('before')!r} after={entry.get('after')!r} marked={entry.get('marked')!r}",
               f"field {truth['text']!r} sel={truth.get('selected')}" if truth else "no reading",
               ("truthful" if truthful else "UNTRUTHFUL") + f"; {harm}")
    if acted:
        first_sync = min((e["_at"] for e in syncs), default=float("inf"))
        unprompted = [e for e in pushes if acted <= e["_at"] < first_sync - 0.01]
        yield (label, "unprompted pushes after the edit", str(len(unprompted)),
               "; ".join(repr(e.get("fields", {}).get("contextBeforeInput")) for e in unprompted), "")


def group_sync(host):
    """Part 1: with nothing marked, does a forced sync (adjust 0, or the
    requiresInputManagerSync flag) change the field, and does the pushed
    state equal the field? Then the host edits a plain `abc` itself."""
    host.open("Hi ", 3)
    trials = []
    for method in ("adjust", "flag", "nudge"):
        trials.append((f"insert abc, {method}", [step(op("insert", text="abc"), then=400),
                                                 step(op("sync", text=method, label=method), then=500)], None))
        trials.append((f"mark+unmark abc, {method}", [step(op("setMarked", text="abc"), then=300),
                                                      step(op("unmark"), then=400),
                                                      step(op("sync", text=method, label=method), then=500)], None))
    edits = [("caret to start", lambda: host.act("caretStart"), 1.5),
             ("host clears", lambda: host.act("clear"), 1.5),
             ("host appends", lambda: host.act("append", text=" +host"), 1.5),
             ("real tap at start", lambda: tap(*host.start_point()), 6.0)]
    for label, edit, wait in edits:
        trials.append((label, [step(op("insert", text="abc"), then=400)], (edit, wait)))
    only = [t for t in os.environ.get("DRAFT_PROBE_TRIALS", "").split(",") if t]
    for label, steps, edit in trials:
        if only and label not in only:
            continue
        if not host.reset("Hi ", 3):
            yield (label, "not measured: the field did not reset", "", "", "")
            continue
        log = run(steps, timeoutMs=1500)
        acted = None
        if edit:
            acted = time.time()
            edit[0]()
            time.sleep(edit[1])
            log += run([step(op("sync", text="adjust", label="adjust"), then=400),
                        step(op("sync", text="flag", label="flag"), then=400),
                        step(op("sync", text="nudge", label="nudge"), then=400)], timeoutMs=1500)
        yield from sync_rows(host, label, log, acted)


# ---------------------------------------------------------------- swaps

APPEND = " +host"
THOUSAND_RAW = (LONG_RAW + " ") * 4
THOUSAND_RAW = THOUSAND_RAW[:1000].strip()
THOUSAND_WRITTEN = (LONG_WRITTEN + " ") * 4
THOUSAND_WRITTEN = THOUSAND_WRITTEN[:1000].strip()


class Run:
    """One scenario: segments of probe steps and host edits, and the final
    texts that count as swapped or kept."""

    def __init__(self, mech, pre, post, sp):
        self.mech, self.pre, self.post, self.sp = mech, pre, post, sp
        self.segments = []

    def begin(self, name, raw, then=0):
        if self.mech == "S":
            self.segments.append([step(op("draft", id=name, text=raw), then=then or 300)])
        else:
            self.segments.append([step(op("pBegin", id=name, text=raw, mech=self.mech), then=then or 100)])

    def swap(self, name, written, then=0):
        if self.mech == "S":
            self.segments.append([step(op("written", id=name, text=written), then=then or 1500)])
        else:
            self.segments.append([step(op("pSwap", id=name, text=written), then=then or 400)])

    def probe(self, *ops, then=300):
        self.segments.append([step(*ops, then=then)])

    def edit(self, action, wait):
        self.segments.append((action, wait))


def scenarios(host, mech, start):
    """(name, Run, swapped texts, kept texts) for one start."""
    name_start, text, cursor = start
    pre, post = text[:cursor], text[cursor:]
    sp = " " if post else ""
    out = []

    def single(name, raw, written, middle=None):
        r = Run(mech, pre, post, sp)
        r.begin("d1", raw + sp)
        if middle:
            middle(r)
        else:
            r.probe(op("sample", label="held"), then=1000)
        r.swap("d1", written + sp)
        return r

    def both(raw, written, suffix=""):
        return [pre + written + sp + suffix + post], [pre + raw + sp + suffix + post]

    r = single("earlier", RAW, WRITTEN)
    out.append(("earlier text, dictation", r, *both(RAW, WRITTEN)))

    r = Run(mech, pre, post, sp)
    r.begin("d1", RAW)
    r.probe(then=1000)
    r.swap("d1", WRITTEN)
    r.probe(op("key", text=" Noted"), then=600)
    r.begin("d2", " and again" + sp)
    r.probe(then=1000)
    r.swap("d2", " and again." + sp)
    combos = [pre + a + " Noted" + b + sp + post for a in (WRITTEN, RAW) for b in (" and again.", " and again")]
    out.append(("dictation, Noted, dictation", r, combos[:1], combos[1:]))

    r = Run(mech, pre, post, sp)
    r.begin("d1", RAW, then=600)
    r.begin("d2", " and again" + sp, then=600)
    r.swap("d1", WRITTEN, then=800)
    r.swap("d2", " and again." + sp)
    combos = [pre + a + b + sp + post for a in (WRITTEN, RAW) for b in (" and again.", " and again")]
    out.append(("two back to back", r, combos[:1], combos[1:]))

    def key_delete(r):
        r.probe(op("key", text="k"), then=300)
        r.probe(op("backspace"), then=500)
    out.append(("key and Delete while draft", single("kd", RAW, WRITTEN, key_delete), *both(RAW, WRITTEN)))
    out.append(("300-character draft", single("long", LONG_RAW, LONG_WRITTEN), *both(LONG_RAW, LONG_WRITTEN)))
    out.append(("1000-character draft", single("long", THOUSAND_RAW, THOUSAND_WRITTEN),
                *both(THOUSAND_RAW, THOUSAND_WRITTEN)))
    out.append(("Tamil with an emoji", single("ta", TAMIL_RAW, TAMIL_WRITTEN), *both(TAMIL_RAW, TAMIL_WRITTEN)))

    def letter(r):
        r.probe(op("key", text="k"), then=800)
    out.append(("VoiceiQ letter key", single("k", RAW, WRITTEN, letter),
                [pre + WRITTEN + sp + "k" + post], [pre + RAW + sp + "k" + post]))

    def delete(r):
        r.probe(op("backspace"), then=800)
    kept = (RAW + sp)[:-1]
    out.append(("VoiceiQ Delete key", single("del", RAW, WRITTEN, delete),
                [pre + WRITTEN + sp + post], [pre + kept + post]))

    def caret(r):
        r.edit(lambda: host.act("caretStart"), 1.0)
    out.append(("caret moved by host", single("c", RAW, WRITTEN, caret), *both(RAW, WRITTEN)))

    def clear(r):
        r.edit(lambda: host.act("clear"), 1.0)
    out.append(("text cleared by host", single("cl", RAW, WRITTEN, clear), [], [""]))

    def append(r):
        r.edit(lambda: host.act("append", text=APPEND), 1.0)
    out.append(("text appended by host", single("ap", RAW, WRITTEN, append),
                [pre + WRITTEN + sp + post + APPEND], [pre + RAW + sp + post + APPEND]))

    def tap_start(r):
        r.edit(lambda: tap(*host.start_point()), 6.0)
    out.append(("real tap elsewhere", single("t", RAW, WRITTEN, tap_start), *both(RAW, WRITTEN)))

    if os.environ.get("DRAFT_PROBE_DISMISS"):
        # A dismissed keyboard's probe never finishes the swap command, and
        # the next field's first command then times out too.
        def dismiss(r):
            r.probe(op("dismiss"), then=1000)
        out.append(("keyboard dismissed", single("dis", RAW, WRITTEN, dismiss), *both(RAW, WRITTEN)))
    return out


def classify(got, swapped, kept, slots_raw, written_pieces, pre, post, host_upper, trailing_dropped=False,
             host_refuses=False):
    if trailing_dropped:
        # A contenteditable's innerText drops a trailing space.
        swapped, kept = [t.rstrip() for t in swapped], [t.rstrip() for t in kept]
        got = got.rstrip()
    if host_refuses and got == pre + post:
        return "refused", "the field takes no text"
    if got in swapped:
        return "swapped", ""
    if got in kept:
        return "kept", ""
    if host_upper:
        if got in [s.upper() for s in swapped]:
            return "swapped", "host upper-cased"
        if got in [k.upper() for k in kept]:
            return "kept", "host upper-cased"
    squash = lambda t: "".join(t.split()).lower()
    if squash(got) in [squash(t) for t in swapped]:
        return "spacing only", "swapped"
    if squash(got) in [squash(t) for t in kept]:
        return "spacing only", "kept"
    low = got.lower()
    kinds = []
    if pre.strip() and not low.startswith(pre.strip().lower()):
        kinds.append("earlier text lost or changed")
    if post and not low.rstrip().endswith(post.strip().lower()) and APPEND.lower() not in low:
        kinds.append("earlier text lost or changed")
    if any(r.lower().strip() and r.lower().strip() in low for r in slots_raw) and \
            any(w.lower().strip() and w.lower().strip() in low for w in written_pieces):
        kinds.append("a dictation there twice")
    if not kinds:
        kinds.append("leftover fragments")
    return "FAIL", "; ".join(dict.fromkeys(kinds))


STARTS = [("end", "Hi ", 3), ("middle", "Hi there", 3)]


def group_swap(mech):
    def group(host):
        only = [n for n in os.environ.get("DRAFT_PROBE_SCENARIOS", "").split("|") if n]
        starts = [s for s in STARTS if s[0] in os.environ.get("DRAFT_PROBE_STARTS", "end,middle").split(",")]
        empty_done = False
        for start in starts:
            host.open(start[1], start[2])
            items = scenarios(host, mech, start)
            if not empty_done:
                # A draft into an empty field, once per host.
                empty_done = True
                r = Run(mech, "", "", "")
                r.begin("d1", RAW)
                r.probe(then=1000)
                r.swap("d1", WRITTEN)
                items.insert(0, ("empty field", r, [WRITTEN], [RAW], ("empty", "", 0)))
            for item in items:
                name, r, swapped, kept = item[:4]
                begin = item[4] if len(item) > 4 else start
                if only and name not in only:
                    continue
                yield from one(host, mech, begin, name, r, swapped, kept)
                if name == "keyboard dismissed":
                    # The dismissed keyboard's probe never finishes the swap
                    # command and takes no other: end its process.
                    subprocess.run(["pkill", "-f", f"{probe.udid()}.*VoiceIQKeyboard"])
                    time.sleep(1)
                    host.open(start[1], start[2])
    return group


def one(host, mech, start, name, r, swapped, kept):
    if not host.reset(start[1], start[2]):
        host.open(start[1], start[2])
        if not host.reset(start[1], start[2]):
            yield (mech, start[0], name, "not measured", "the field did not reset", "")
            return
    log = run([step(op("idle"), op("pReset"), then=200)])
    from round3 import keyboard_log
    seen = set(keyboard_log())
    swap_sent = None
    for segment in r.segments:
        if isinstance(segment, tuple):
            try:
                segment[0]()
            except RuntimeError as error:
                yield (mech, start[0], name, "not measured", str(error), "", "", "", "")
                return
            time.sleep(segment[1])
            continue
        if any(o["op"] in ("pSwap", "written") for s in segment for o in s["ops"]) and swap_sent is None:
            swap_sent = time.time()
        try:
            log += run(segment, timeout=30)
        except RuntimeError as error:
            # A dismissed keyboard stops reading commands until a field opens.
            final = host.truth(time.time())
            yield (mech, start[0], name, "not measured", f"{error}; the keyboard took no command after this",
                   repr(final["text"] if final else None), "", "", "")
            return
    time.sleep(0.6)
    log += run([step(op("idle"), then=300)])
    final = host.truth(time.time())
    got = final["text"] if final else ""
    raws = [RAW, LONG_RAW, THOUSAND_RAW, TAMIL_RAW, "and again"]
    writtens = [WRITTEN, LONG_WRITTEN, THOUSAND_WRITTEN, TAMIL_WRITTEN, "and again."]
    pre, post = start[1][:start[2]], start[1][start[2]:]
    verdict, kind = classify(got, swapped, kept, raws, writtens, pre, post, host.field == "uppercase",
                             host.field == "contenteditable", host.field == "refusing")
    rules = [f"{e['id']}: {e['rule']}" for e in log if e.get("proto") == "stop"]
    done = [f"{e['id']}: {e['result']} in {e.get('tookMs')} ms, {e.get('deletes', 0)} Deletes"
            + (f", restored {e['restored']!r}" if e.get("restored") else "") for e in log if e.get("proto") == "done"]
    lat = sorted(e["latencyMs"] for e in log if e.get("proto") == "sync" and e.get("answered") and "latencyMs" in e)
    missed = sum(1 for e in log if e.get("proto") == "sync" and not e.get("answered"))
    syncs = f"syncs {len(lat)} answered (median {lat[len(lat) // 2]} ms, max {lat[-1]} ms), {missed} unanswered" if lat \
        else f"syncs 0 answered, {missed} unanswered"
    timing = ""
    if swap_sent and final:
        settled = [e["_at"] for e in host.history(swap_sent) if e["text"] == got]
        if settled:
            timing = f"final text {int((settled[0] - swap_sent) * 1000)} ms after the swap began"
    notes = [line.split("] ", 1)[-1] for line in keyboard_log() if line not in seen]
    yield (mech, start[0], name, verdict, kind, repr(got)[:400], "; ".join(rules + done), timing,
           syncs if mech != "S" else " / ".join(notes)[:600])


GROUPS = {"SYNC": group_sync, "S": group_swap("S"), "P": group_swap("P"), "H": group_swap("H")}
