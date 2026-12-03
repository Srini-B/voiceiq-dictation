#!/usr/bin/env python3
"""Draft probe suite: what a VoiceiQ keyboard can know about a host field.

    probe.py setup                 new Simulator, apps installed, keyboard on
    probe.py suite HOST [GROUPS]   runs scenario groups (default A E F G;
                                   SYNC S P H from swap.py)
    probe.py raw HOST FILE.json    runs one probe command, prints its log
    probe.py dump HOST             the proxy's class, methods and ivars
    probe.py teardown              shuts the Simulator down and deletes it

HOST is zoo:<kind> (textField textView swiftUITextField swiftUITextEditor
secure search controlled reformatting refusing), zooweb:<page field> or
safari:<page field> (textarea input contenteditable controlled uppercase
quill). See README.md for what each group does and how to read the output.
"""
import json
import os
import subprocess
import sys
import time
import urllib.request
from urllib.parse import quote

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
STATE_DIR = os.path.join(os.environ.get("TMPDIR", "/tmp"), "voiceiq-draft-probe")
STATE = os.path.join(STATE_DIR, "state.json")
PORT = int(os.environ.get("DRAFT_PROBE_PORT", "8765"))
APP_ID = "io.blue.voiceiq.ios"
KEYBOARD_ID = "io.blue.voiceiq.ios.keyboard"
ZOO_ID = "io.blue.voiceiq.fieldzoo"
GROUP = "group.io.blue.voiceiq"
PRIVATE_PATHS = [p for p in os.environ.get("DRAFT_PROBE_PATHS", "").split(",") if p]


def sh(*args, check=True, timeout=120):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    if check and result.returncode != 0:
        raise SystemExit(f"{' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def state():
    with open(STATE) as handle:
        return json.load(handle)


def udid():
    return state()["udid"]


# ---------------------------------------------------------------- setup


def setup():
    os.makedirs(STATE_DIR, exist_ok=True)
    runtime = [r for r in json.loads(sh("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]
               if r["platform"] == "iOS" and r["isAvailable"]][-1]["identifier"]
    name = f"DraftProbe-{int(time.time())}"
    device = sh("xcrun", "simctl", "create", name, os.environ.get("DRAFT_PROBE_DEVICE", "iPhone 17 Pro"), runtime)
    with open(STATE, "w") as handle:
        json.dump({"udid": device, "name": name}, handle)
    sh("xcrun", "simctl", "boot", device)
    sh("xcrun", "simctl", "bootstatus", device, "-b", timeout=600)
    products = os.environ.get("DRAFT_PROBE_PRODUCTS",
                              os.path.join(ROOT, "build", "probe", "Build", "Products", "Debug-iphonesimulator"))
    sh("xcrun", "simctl", "install", device, os.path.join(products, "VoiceiQ.app"))
    zoo = sh(os.path.join(HERE, "zoo", "build-zoo.sh"), os.path.join(STATE_DIR, "zoo")).splitlines()[-1]
    sh("xcrun", "simctl", "install", device, zoo)
    # The page's rich editor (Quill), fetched from npm, not committed.
    vendor = os.path.join(HERE, "web", "vendor")
    if not os.path.exists(os.path.join(vendor, "quill.js")):
        os.makedirs(vendor, exist_ok=True)
        tarball = sh("npm", "pack", "quill@2.0.3", "--pack-destination", STATE_DIR).splitlines()[-1]
        sh("tar", "xzf", os.path.join(STATE_DIR, tarball), "-C", STATE_DIR)
        for name in ("quill.js", "quill.snow.css"):
            sh("cp", os.path.join(STATE_DIR, "package", "dist", name), vendor)
    # The VoiceiQ keyboard on, and the one every field opens with; Full
    # Access as a TCC row (the recipe of the 2026-11-28 runs).
    spawn = ["xcrun", "simctl", "spawn", device, "defaults", "write"]
    sh(*spawn, "-g", "AppleKeyboards", "-array", "en_IN@sw=QWERTY;hw=Automatic;ml=100", "emoji@sw=Emoji", KEYBOARD_ID)
    sh(*spawn, "-g", "AppleKeyboardsExpanded", "-int", "1")
    sh(*spawn, "com.apple.keyboard.preferences", "KeyboardsCurrentAndNext", "-array", KEYBOARD_ID, KEYBOARD_ID,
       "en_IN@sw=QWERTY;hw=Automatic;ml=100")
    sh(*spawn, "com.apple.keyboard.preferences", "KeyboardLastUsed", KEYBOARD_ID)
    sh(*spawn, "com.apple.keyboard.preferences", "KeyboardLastUsedForLanguage", "-dict", "ASCIICapable", KEYBOARD_ID,
       "en_IN", KEYBOARD_ID)
    sh(*spawn, APP_ID, "mobileOnboardingDone", "-bool", "true")
    tcc = os.path.expanduser(f"~/Library/Developer/CoreSimulator/Devices/{device}/data/Library/TCC/TCC.db")
    for client in (APP_ID, KEYBOARD_ID):
        sh("sqlite3", tcc, "insert or replace into access (service, client, client_type, auth_value, auth_reason, "
           f"auth_version, flags) values ('kTCCServiceKeyboardNetwork','{client}',0,2,4,1,0)")
    sh("xcrun", "simctl", "shutdown", device)
    sh("xcrun", "simctl", "boot", device)
    sh("xcrun", "simctl", "bootstatus", device, "-b", timeout=600)
    # Launch the app once so the App Group container exists.
    sh("xcrun", "simctl", "launch", device, APP_ID, check=False)
    time.sleep(3)
    sh("xcrun", "simctl", "terminate", device, APP_ID, check=False)
    print(device)


def teardown():
    device = udid()
    sh("xcrun", "simctl", "shutdown", device, check=False)
    sh("xcrun", "simctl", "delete", device, check=False)
    os.remove(STATE)


def server():
    """The page server, started once and left running for the suite."""
    log = os.path.join(STATE_DIR, "page.jsonl")
    try:
        urllib.request.urlopen(f"http://127.0.0.1:{PORT}/fields.html", timeout=1).read()
    except Exception:
        subprocess.Popen([sys.executable, os.path.join(HERE, "web", "server.py"), str(PORT), log],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        time.sleep(1)
    return log


# ---------------------------------------------------------------- files


def probe_dir():
    group = sh("xcrun", "simctl", "get_app_container", udid(), APP_ID, GROUP)
    path = os.path.join(group, "probe")
    os.makedirs(path, exist_ok=True)
    return path


def read_jsonl(path, since=0.0):
    if not os.path.exists(path):
        return []
    out = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            stamp = entry.get("at") or (entry.get("t", 0) / 1000)
            if stamp >= since:
                entry["_at"] = stamp
                out.append(entry)
    return out


def zoo_log():
    return os.path.join(sh("xcrun", "simctl", "get_app_container", udid(), ZOO_ID, "data"), "Documents", "zoo.jsonl")


# ---------------------------------------------------------------- hosts


class Host:
    """Opens a fresh field holding `text` with the cursor at `cursor`, and
    reads its ground truth (text, marked range, selection) at a time."""

    def __init__(self, spec):
        self.kind, _, self.field = spec.partition(":")
        self.page_log = os.path.join(STATE_DIR, "page.jsonl")

    def open(self, text, cursor):
        device = udid()
        self.opened = time.time()
        if self.kind == "app":
            # app:<bundle>:<label>:<label>... launches a system app, taps each
            # accessibility label in turn to reach a field, then types the
            # starting text through the probe.
            bundle, *labels = self.field.split(":")
            sh("xcrun", "simctl", "terminate", device, bundle, check=False)
            sh("xcrun", "simctl", "launch", device, bundle)
            time.sleep(3)
            for label in labels:
                tap_label(label)
            wait_attached(self.opened)
            run([step(op("insert", text=text), then=300), step(op("adjust", n=cursor - len(text)), then=500)])
            return None
        if self.kind == "rn":
            # rn:<exp:// URL>: a controlled React Native TextInput in Expo Go
            # (scripts/draft-probe/rn/App.js), which starts as "Hi " and logs
            # to the page server as page "rn".
            server()
            sh("xcrun", "simctl", "terminate", device, "host.exp.Exponent", check=False)
            sh("xcrun", "simctl", "openurl", device, self.field)
            return wait_attached(self.opened, timeout=90)
        if self.kind == "zoo":
            sh("xcrun", "simctl", "launch", "--terminate-running-process", device, ZOO_ID,
               "-field", self.field, "-text", text, "-cursor", str(cursor))
        else:
            server()
            # One page instance per open: older tabs poll for their own edits.
            self.instance = f"{self.field}-{int(time.time() * 1000)}"
            url = (f"http://{os.environ.get('DRAFT_PROBE_ORIGIN', '127.0.0.1')}:{PORT}/fields.html?field={self.field}&text={quote(text)}"
                   f"&cursor={cursor}&r={self.instance}"
                   + ("&log=off" if os.environ.get("DRAFT_PAGE_LOG") == "off" else ""))
            if self.kind == "zooweb":
                sh("xcrun", "simctl", "launch", "--terminate-running-process", device, ZOO_ID,
                   "-field", "web", "-url", url)
            else:
                sh("xcrun", "simctl", "openurl", device, url)
            for attempt in range(3):
                time.sleep(3)
                # Quill's toolbar sits above its editor.
                tap(120, 200) if self.field == "quill" else tap_field()
                try:
                    return wait_attached(self.opened, timeout=8)
                except RuntimeError:
                    continue
        return wait_attached(self.opened)

    def history(self, since):
        """Every ground-truth entry from `since` on (zoo, zooweb and safari)."""
        return [e for e in (self.truth(None) or []) if e["_at"] >= since]

    def act(self, what, **fields):
        """The host's own edit to its field: rewrite (page fields), reset
        (text, cursor), caretStart, clear, append (text)."""
        body = json.dumps(dict(fields, do=what)).encode()
        if self.kind == "zoo":
            path = os.path.join(os.path.dirname(zoo_log()), "act.json")
            with open(path + ".tmp", "wb") as handle:
                handle.write(body)
            os.replace(path + ".tmp", path)
        elif self.kind in ("zooweb", "safari"):
            urllib.request.urlopen(urllib.request.Request(
                f"http://127.0.0.1:{PORT}/act?page={self.instance}", data=body, method="POST"), timeout=2).read()
        else:
            raise RuntimeError(f"{self.kind} hosts take no scripted edits")

    def reset(self, text, cursor):
        """Puts `text` in the open field with the cursor at `cursor`, waits
        until the field shows it, then syncs the keyboard's copy. A system app
        is relaunched instead and the text typed again."""
        if self.kind == "app":
            self.open(text, cursor)
            return True
        sent = time.time()
        self.act("reset", text=text, cursor=cursor)
        deadline = sent + 8
        while time.time() < deadline:
            now = self.truth(time.time())
            # A contenteditable's innerText drops a trailing space.
            if (time.time() - sent > 0.3 and now and now["text"].rstrip() == text.rstrip()
                    and (now.get("selected") or [None])[0] == cursor):
                break
            time.sleep(0.1)
        else:
            return False
        time.sleep(0.3)
        # A nudge, so the keyboard's copy is the field's again.
        if os.environ.get("DRAFT_PROBE_RESET_SYNC", "nudge") != "none":
            run([step(op("adjust", n=-1), then=300), step(op("adjust", n=1), then=300)])
        return True

    def start_point(self):
        """A point just before the field's first character."""
        frame = field_frame()
        if frame:
            return frame["x"] + 6, frame["y"] + min(20, frame["height"] / 2)
        return (24, 99) if self.kind == "zoo" else (30, 102)

    def truth(self, at):
        """The last ground-truth entry at or before `at`. A system app's field
        is read now from the accessibility tree (no history, no marked range)."""
        if self.kind == "app":
            if time.time() - at > 1.5:
                return None
            node = field_node()
            return {"text": node.get("AXValue") or "", "marked": "not readable"} if node else None
        path = zoo_log() if self.kind == "zoo" else self.page_log
        page = "rn" if self.kind == "rn" else self.field
        entries = [e for e in read_jsonl(path, self.opened) if "text" in e and "event" not in e
                   and (self.kind == "zoo" or e.get("page") == page)
                   and (self.kind not in ("safari", "zooweb") or e.get("r") == self.instance)]
        if at is None:
            return entries
        before = [e for e in entries if e["_at"] <= at]
        if not before:
            return None
        found = dict(before[-1])
        if self.kind == "zooweb":
            native = [e for e in read_jsonl(zoo_log(), self.opened) if "nativeMarked" in e and e["_at"] <= at]
            if native:
                found["native"] = native[-1]
        return found


def tap_field():
    """Taps the page's one field (top of the web view) so it takes focus."""
    target = field_frame()
    x, y = (target["x"] + min(60, target["width"] / 2), target["y"] + target["height"] / 2) if target else (120, 140)
    tap(x, y)


def tap_label(label):
    """Taps the element whose accessibility label is `label`."""
    for _ in range(6):
        found = []

        def walk(node):
            if node.get("AXLabel") == label:
                found.append(node["frame"])
            for child in node.get("children") or []:
                walk(child)

        try:
            for node in json.loads(sh("axe", "describe-ui", "--udid", udid(), check=False) or "[]"):
                walk(node)
        except ValueError:
            pass
        if found:
            frame = found[-1]
            tap(frame["x"] + frame["width"] / 2, frame["y"] + frame["height"] / 2)
            time.sleep(1.5)
            return
        time.sleep(1)
    raise RuntimeError(f"no element labelled {label!r}")


def field_node():
    """The first text field or text area in the accessibility tree."""
    found = []

    def walk(node):
        if not found and node.get("type") in ("TextArea", "TextField", "SearchField"):
            found.append(node)
        for child in node.get("children") or []:
            walk(child)

    try:
        for node in json.loads(sh("axe", "describe-ui", "--udid", udid(), check=False) or "[]"):
            walk(node)
    except ValueError:
        pass
    return found[0] if found else None


def field_frame():
    """The frame of the first text field or text area in the accessibility tree."""
    try:
        tree = json.loads(sh("axe", "describe-ui", "--udid", udid(), check=False) or "[]")
    except ValueError:
        tree = []
    target = None

    def walk(node):
        nonlocal target
        if target:
            return
        # Safari's address bar is a text field too.
        if node.get("type") in ("TextArea", "TextField") and node.get("AXLabel") != "Address":
            target = node.get("frame")
        for child in node.get("children") or []:
            walk(child)

    for node in tree if isinstance(tree, list) else [tree]:
        walk(node)
    return target


def tap(x, y):
    """`axe tap` does not reach iOS 27 Simulator apps; a touch down and up does."""
    sh("axe", "touch", "-x", str(int(x)), "-y", str(int(y)), "--down", "--up", "--delay", "0.08",
       "--udid", udid(), check=False)


def wait_attached(since, timeout=30):
    """Waits for the probe to attach in a field opened after `since`."""
    log = os.path.join(probe_dir(), "log.jsonl")
    deadline = time.time() + timeout
    while time.time() < deadline:
        attached = [e for e in read_jsonl(log, since) if e.get("event") == "attached"]
        if attached:
            time.sleep(1.0)
            return attached[-1]["documentIdentifier"]
        time.sleep(0.3)
    raise RuntimeError("the VoiceiQ keyboard did not appear in the field")


# ---------------------------------------------------------------- commands

counter = [0]


def run(steps, timeout=60, **extra):
    """Sends one command; returns its log entries and the callbacks during it."""
    counter[0] += 1
    folder = probe_dir()
    command_id = f"c{int(time.time() * 1000)}-{counter[0]}"
    sent = time.time()
    body = dict(extra, id=command_id, steps=steps)
    if PRIVATE_PATHS:
        body["paths"] = PRIVATE_PATHS
    tmp = os.path.join(folder, "cmd.tmp")
    with open(tmp, "w") as handle:
        json.dump(body, handle)
    os.replace(tmp, os.path.join(folder, "cmd.json"))
    deadline = time.time() + timeout
    done = os.path.join(folder, "done")
    while time.time() < deadline:
        if os.path.exists(done) and open(done).read() == command_id:
            break
        time.sleep(0.2)
    else:
        raise RuntimeError(f"command {command_id} did not finish")
    return [e for e in read_jsonl(os.path.join(folder, "log.jsonl"), sent - 1) if e.get("cmd") == command_id]


def op(name, **fields):
    return dict(op=name, **fields)


def step(*ops, then=0):
    return {"ops": list(ops), "thenMs": then}


def fmt_truth(entry):
    if not entry:
        return "no reading"
    marked = entry.get("marked")
    if "composing" in entry:
        marked = "composing" if entry["composing"] else None
    out = f"{entry['text']!r} marked={marked} sel={entry.get('selected')}"
    if entry.get("native"):
        out += f" native(marked={entry['native']['nativeMarked']} {entry['native'].get('markedText')!r} sel={entry['native'].get('selected')})"
    return out


def fmt_proxy(entry):
    out = (f"before={entry.get('before')!r} after={entry.get('after')!r} "
           f"selectedText={entry.get('selectedText')!r} hasText={entry.get('hasText')}")
    if entry.get("private"):
        out += " private=" + json.dumps(entry["private"], ensure_ascii=False)
    if entry.get("event") == "hostState":
        out += f" pushed={entry.get('state', '')[:400]!r}"
    return out


def write_row(prefix, entry):
    """A write the keyboard process made to the field, with who made it."""
    who = "probe" if any("DraftProbe" in f for f in entry.get("from", [])) else "; ".join(entry.get("from", []))[:160]
    return (*prefix, "write", f"{entry['ms']}ms", f"{entry['call']}({entry['argument'][:40]!r})", f"from {who}")


def is_reading(entry):
    return entry.get("event") in ("sample", "hostState") or entry.get("event", "").endswith("Change")


# ---------------------------------------------------------------- groups

STARTS = [start for start in [("end", "Hi ", 3), ("middle", "Hi there", 3)]
          if start[0] in os.environ.get("DRAFT_PROBE_STARTS", "end,middle").split(",")]


def group_a(host):
    """A (B with DRAFT_PROBE_PATHS): setMarkedText("abc") alone, sampled at 0,
    100, 500 and 1500 ms, with every callback; then C: insertText("XYZ") in a
    later turn."""
    for name, text, cursor in STARTS:
        host.open(text, cursor)
        log = run([
            step(op("sample", label="pre"), then=200),
            step(op("setMarked", text="abc"), then=0),
            step(op("sample", label="A0"), then=100),
            step(op("sample", label="A100"), then=400),
            step(op("sample", label="A500"), then=1000),
            step(op("sample", label="A1500"), then=100),
            step(op("insert", text="XYZ"), then=600),
            step(op("sample", label="C600"), then=0),
        ])
        for entry in log:
            if entry.get("event") == "write":
                yield write_row((name,), entry)
            if is_reading(entry):
                label = entry.get("label") or entry.get("event")
                yield ((name, label, f"{entry['ms']}ms", fmt_truth(host.truth(entry["_at"])), fmt_proxy(entry)))
        expected = text[:cursor] + "XYZ" + text[cursor:]
        final = host.truth(time.time())
        verdict = "pass" if final and final["text"] == expected else "FAIL"
        yield ((name, "C result", verdict, f"expected {expected!r}", f"actual {fmt_truth(final)}"))


def group_e(host):
    """E: adjustTextPosition(0), and each selector in DRAFT_PROBE_PERFORM sent
    to the proxy: does the host send fresh state, does the draft stay marked."""
    selectors = [s for s in os.environ.get("DRAFT_PROBE_PERFORM", "").split(",") if s]
    trials = [("adjust 0", [op("adjust", n=0)]),
              ("insert empty", [op("insert", text="")]),
              # The one flag in the output a keyboard sends that names a sync
              # (`_UIInputViewControllerOutput.requiresInputManagerSync`).
              ("output requiresInputManagerSync", [op("perform", selector="_willPerformOutputOperation"),
                                                   op("perform", selector="_createControllerOutputIfNecessary"),
                                                   op("setValue", path="_controllerOutput.requiresInputManagerSync", n=1),
                                                   op("perform", selector="_didPerformOutputOperation")])]
    trials += [(s, [op("perform", selector=s)]) for s in selectors]
    for label, trial in trials:
        host.open("Hi ", 3)
        log = run([
            step(op("setMarked", text="abc"), then=300),
            step(op("sample", label="before"), then=0),
            step(*trial, then=300),
            step(op("sample", label="after"), then=0),
        ])
        for entry in log:
            if entry.get("event") == "write":
                yield write_row((label,), entry)
            if is_reading(entry):
                yield ((label, entry.get("label") or entry["event"], f"{entry['ms']}ms",
                             fmt_truth(host.truth(entry["_at"])), fmt_proxy(entry)))
            if entry.get("op") in ("perform", "setValue"):
                yield ((label, f"{entry['op']} {entry.get('selector') or entry.get('path')}", "", str(entry.get("result", ""))[:300], ""))


def group_d(host):
    """D: while "abc" is marked, the field changes from outside the keyboard:
    a tap elsewhere in the text, a hardware-keyboard key (axe type), and for
    page fields the page's script setting its own value. Samples every 250 ms."""
    import threading
    actions = [("tap at start", lambda: tap(*host.start_point())),
               ("hardware key Q", lambda: sh("axe", "type", "Q", "--udid", udid(), check=False))]
    if host.kind != "zoo":
        actions.append(("script rewrite", lambda: host.act("rewrite")))
    for label, action in actions:
        host.open("Hi ", 3)
        acted = []
        timer = threading.Timer(1.0, lambda: (acted.append(time.time()), action()))
        timer.start()
        log = run([step(op("setMarked", text="abc"), then=250)]
                  + [step(op("sample", label=f"s{i}"), then=250) for i in range(14)])
        timer.join()
        start = next((e["_at"] for e in log if e.get("event") == "start"), None)
        for entry in log:
            if entry.get("event") == "write":
                yield write_row((label,), entry)
            if is_reading(entry):
                yield (label, entry.get("label") or entry["event"], f"{entry['ms']}ms",
                       fmt_truth(host.truth(entry["_at"])), fmt_proxy(entry))
        if acted and start:
            yield (label, "action sent", f"{int((acted[0] - start) * 1000)}ms", "", "")


F_TEXTS = [("abc", "abc"),
           ("300 chars", ("The quick brown fox jumps over the lazy dog while the band plays on. " * 5)[:300]),
           ("tamil+wave", "வணக்கம் 👋"),
           ("family", "👨‍👩‍👧‍👦")]


def counts(text):
    # Grapheme counts are Swift's String.count (measured with swift).
    graphemes = {"வணக்கம் 👋": 7, "👨‍👩‍👧‍👦": 1}.get(text, len(text))
    return {"grapheme": graphemes, "codepoint": len(text), "utf16": len(text.encode("utf-16-le")) // 2}


def group_f(host):
    """F: a draft made plain by unmarkText alone in a turn, then deleteBackward
    once per unit and insertText("W"), in one turn and over two turns."""
    texts = [t for t in F_TEXTS if not os.environ.get("DRAFT_PROBE_F") or t[0] in os.environ["DRAFT_PROBE_F"].split(",")]
    for label, text in texts:
        seen = set()
        for unit, n in counts(text).items():
            if n is None or n in seen:
                continue
            seen.add(n)
            for split in ("one turn", "two turns"):
                host.open("Hi ", 3)
                if split == "one turn":
                    tail = [step(op("delete", n=n), op("insert", text="W"), then=600)]
                else:
                    tail = [step(op("delete", n=n), then=300), step(op("insert", text="W"), then=600)]
                log = run([step(op("setMarked", text=text), then=300), step(op("unmark"), then=400),
                           step(op("sample", label="plain"), then=0)] + tail + [step(op("sample", label="after"))])
                final = host.truth(time.time())
                plain = [e for e in log if e.get("label") == "plain"]
                after = [e for e in log if e.get("label") == "after"]
                verdict = "pass" if final and final["text"] == "Hi W" else "FAIL"
                yield ((label, f"{n} Deletes ({unit})", split, verdict, fmt_truth(final),
                             "plain: " + (fmt_proxy(plain[-1]) if plain else ""),
                             "after: " + (fmt_proxy(after[-1]) if after else "")))


RAW = "so this is what i said"
WRITTEN = "so this is what I wrote."
LONG_RAW = ("we should move the launch to thursday because the build is not ready and the team needs two more days " * 3)[:300].strip()
LONG_WRITTEN = ("We should move the launch to Thursday, because the build is not ready and the team needs two more days. " * 3)[:300].strip()
TAMIL_RAW = "வணக்கம் நண்பா 👋 எப்படி இருக்கீங்க"
TAMIL_WRITTEN = "வணக்கம் நண்பரே 👋 எப்படி இருக்கிறீர்கள்?"


def dictation(name, raw, written, delay_ms=1000):
    return [step(op("draft", id=name, text=raw), then=delay_ms),
            step(op("sample", label=f"{name} marked"), then=0),
            step(op("written", id=name, text=written), then=1500)]


def squash(text):
    return " ".join(text.split()).lower()


def group_g(host):
    """G: whole dictations through the keyboard's real draft code."""
    scenarios = [
        ("earlier text, dictation", dictation("d1", RAW, WRITTEN), [WRITTEN]),
        ("dictation, Noted, dictation",
         dictation("d1", RAW, WRITTEN) + [step(op("key", text=" Noted"), then=800)] + dictation("d2", "and again", "and again."),
         [WRITTEN, "Noted", "and again."]),
        ("two back to back",
         [step(op("draft", id="d1", text=RAW), then=600), step(op("draft", id="d2", text="and again"), then=600),
          step(op("written", id="d1", text=WRITTEN), then=800), step(op("written", id="d2", text="and again."), then=1500)],
         [WRITTEN, "and again."]),
        ("key and Delete while marked",
         [step(op("draft", id="d1", text=RAW), then=700), step(op("key", text="k"), then=300),
          step(op("backspace"), then=500), step(op("written", id="d1", text=WRITTEN), then=1500)],
         [RAW]),
        ("300-character draft", dictation("d1", LONG_RAW, LONG_WRITTEN), [LONG_WRITTEN]),
        ("Tamil with an emoji", dictation("d1", TAMIL_RAW, TAMIL_WRITTEN), [TAMIL_WRITTEN]),
    ]
    only = os.environ.get("DRAFT_PROBE_G")
    for start, text, cursor in STARTS:
        for name, steps, pieces in scenarios:
            if only and name not in only.split(","):
                continue
            host.open(text, cursor)
            run(steps + [step(op("idle"), then=500), step(op("sample", label="end"))], timeout=90)
            final = host.truth(time.time())
            got = final["text"] if final else ""
            expected = text[:cursor] + " ".join(p.strip() for p in pieces) + " " + text[cursor:]
            ok = squash(got) == squash(expected)
            notes = []
            if RAW in got and RAW not in pieces:
                notes.append("raw transcript left in")
            for piece in pieces:
                found = squash(got).count(squash(piece))
                if found > 1:
                    notes.append(f"{piece[:24]!r} twice")
                if found == 0:
                    notes.append(f"{piece[:24]!r} missing")
            yield ((start, name, "pass" if ok else "FAIL", f"expected {expected!r}",
                         f"actual {got!r}", "; ".join(notes)))


GROUPS = {"A": group_a, "D": group_d, "E": group_e, "F": group_f, "G": group_g}


def suite(spec, groups):
    import round3
    import round4
    import round5
    import round6
    import swap
    GROUPS.update(swap.GROUPS)
    GROUPS.update(round3.GROUPS)
    GROUPS.update(round4.GROUPS)
    GROUPS.update(round5.GROUPS)
    GROUPS.update(round6.GROUPS)
    host = Host(spec)
    for name in groups:
        print(f"## {name} in {spec}")
        try:
            for row in GROUPS[name](host):
                print(" | ".join(str(c) for c in row), flush=True)
        except RuntimeError as error:
            print(f"not measured: {error}", flush=True)


def raw_command(spec, path):
    host = Host(spec)
    host.open("Hi ", 3)
    with open(path) as handle:
        steps = json.load(handle)["steps"]
    for entry in run(steps):
        entry.pop("_at", None)
        entry["truth"] = fmt_truth(host.truth(entry["at"]))
        print(json.dumps(entry, ensure_ascii=False))


def dump(spec):
    host = Host(spec)
    host.open("Hi ", 3)
    for entry in run([step(op("dumpClass"), op("dumpIvars", n=2, label="plain"), op("setMarked", text="abc"), then=500),
                      step(op("dumpIvars", n=2, label="marked"), then=0)]):
        for key in ("class", "ivars"):
            if key in entry:
                print(f"===== {key} {entry.get('label', '')}\n{entry[key]}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    command = sys.argv[1]
    if command == "setup":
        setup()
    elif command == "teardown":
        teardown()
    elif command == "suite":
        suite(sys.argv[2], sys.argv[3:] or ["A", "E", "F", "G"])
    elif command == "raw":
        raw_command(sys.argv[2], sys.argv[3])
    elif command == "dump":
        dump(sys.argv[2])
    else:
        raise SystemExit(__doc__)
