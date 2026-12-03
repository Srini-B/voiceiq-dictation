#!/usr/bin/env python3
"""Dictations where the speaker looks something up in another window
(windows_cases.json).

Each case is one dictation with screen context on: the windows and tabs that
were in front and when, what the speaker said, what the speech model heard,
and the spellings only a window shows (a colleague's name in a chat, a
ticket number in a browser tab, a path in Finder). The app's own rules
decide which windows are read and kept (ScreenReads, run by
eval/promptdump on the case's clock) and which of their lines go in the
prompt (PromptV1.screenContext). The prompt goes to the LLM Gateway, and the
answer through the app's post-processing.

Score per call: 0 when the text holds a `must_not` (a screen word nobody
said, or a spoken word changed into a screen word); otherwise 100 x the
share of `must` spellings written exactly, halved when a sentence of the
reference text is missing (`left_out`). "reached" is the share of `must`
spellings that were in the prompt's screen text at all, which needs no model
call: --reach prints it alone. The report lists every miss; --packet prints
the cases for the judge (Gemini 4 Neon through agy, the whole packet as one
task), who scores the written text.

Usage:
  windows.py LABEL [--rounds 3] [--model gpt-6-luna] [--promptdump PATH] [--as-main MAIN_PROMPTDUMP]
  windows.py LABEL --reach [--as-main MAIN_PROMPTDUMP]   # no model calls
  windows.py LABEL --report            # scores results/LABEL.windows.json again
  windows.py LABEL --packet            # JSON lines for the judge
  windows.py LABEL --judge FILE        # the judge's {key: score} beside the measured score
  windows.py LABEL --hear [--only ID]  # fills each case's missing "transcript" (OPENAI_API_KEY, ffmpeg)
  windows.py LABEL --held-out ...      # the "held_out" cases instead of the others
  windows.py LABEL --glance ...        # every looked-at window shows the spec's unrelated "glance" page
--glance asks what a look at a window that has nothing to do with the
dictation costs: no spelling can come from it, so each call scores 100
unless it leaves out a sentence or writes a `must_not`.
Cases marked "held_out" were written after the prompt was tuned on the
others, and nothing is tuned on them: run them to check a result, not to
find one.
--as-main MAIN_PROMPTDUMP scores the app as it was before windows and tabs
were read: `main_captures` models that collector, and main's promptdump
builds the prompt. Needs ASSEMBLYAI_API_KEY, except with --reach.
"""
import argparse
import concurrent.futures
import json
import math
import re
import statistics
import subprocess
import time
import unicodedata
from pathlib import Path

from writer import post, written

HERE = Path(__file__).parent
# A screenshot and its OCR. They took 0.15 to 0.26 s for a TextEdit or Safari
# window on an M2 Mac mini (2026-11-30); 0.8 s leaves room for a slower Mac
# and a denser window.
READ_SECONDS = 0.8


def front(case: dict, at: float) -> dict | None:
    """The page in front at `at` seconds after key-down. Of two switches at
    the same time, the later in the list is in front.

    >>> front({"pages": {"a": 1, "b": 2}, "switches": [{"at": 3.5, "page": "a"}, {"at": 3.5, "page": "b"}]}, 4)
    2
    """
    shown = [s for s in case["switches"] if s["at"] <= at]
    return case["pages"][sorted(shown, key=lambda s: s["at"])[-1]["page"]] if shown else None


def main_captures(case: dict) -> list[str]:
    """What the collector read before this eval existed (main at 52fb1915):
    the window in front at key-down, then the one in front 0.5 s after each
    switch to another app (a switch inside those 0.5 s starts the wait
    again); switching windows or tabs inside one app reads nothing. A read
    is dropped when another window is in front once its screenshot is
    taken, and when it has not finished by key-up. The first read and the
    three most recent are kept.

    >>> page = lambda app, window, line: {"app": app, "window": window, "title": line, "lines": [line]}
    >>> pages = {"mail": page("Mail", 1, "mail"), "tab": page("Chrome", 2, "tab"), "tab2": page("Chrome", 2, "tab2"),
    ...          "chat": page("Slack", 3, "chat")}
    >>> at = lambda *steps: [{"at": t, "page": p} for t, p in steps]
    >>> main_captures({"pages": pages, "keyUp": 9, "switches": at((0, "mail"), (2, "tab"), (4, "tab2"), (6, "mail"))})
    ['mail', 'tab', 'mail']
    >>> main_captures({"pages": pages, "keyUp": 4, "switches": at((0, "mail"), (2, "tab"), (2.3, "chat"), (3, "mail"))})
    ['mail', 'chat']
    >>> main_captures({"pages": pages, "keyUp": 4, "switches": at((0, "mail"), (2, "tab"), (2.3, "chat"), (2.9, "mail"))})
    ['mail']
    >>> main_captures({"pages": pages, "keyUp": 3.2, "switches": at((0, "mail"), (2, "chat"))})
    ['mail']
    >>> main_captures({"pages": pages, "keyUp": 9, "switches": at((0, "mail"), (2, "chat"), (5, "mail"))})
    ['mail', 'chat', 'mail']
    """
    switches = sorted(case["switches"], key=lambda s: s["at"])
    asked = [0.0]
    for before, after in zip(switches, switches[1:]):
        if case["pages"][before["page"]]["app"] != case["pages"][after["page"]]["app"]:
            # The debounce: an app switch inside the 0.5 s replaces the one waiting.
            if len(asked) > 1 and after["at"] < asked[-1]:
                asked.pop()
            asked.append(after["at"] + 0.5)
    texts: list[str] = []
    for at in asked:
        page, shot = front(case, at), front(case, at + 0.15)
        if page is None or shot is None or shot["window"] != page["window"] or at + READ_SECONDS >= case["keyUp"]:
            continue
        if len(texts) >= 4:
            texts.pop(1)
        texts.append("\n".join(shot["lines"]))
    return texts


def request(case: dict, args) -> tuple[str, dict]:
    """The promptdump to run and its input for this case."""
    spec = {"app": case["app"], "window": case["window"], "page": case.get("page"),
            "before": case.get("before", ""), "after": case.get("after", ""), "transcript": case["transcript"],
            "vocabulary": case.get("dictionary", [])}
    if args.as_main:
        return args.as_main, dict(spec, screenText=main_captures(case))
    pages = {name: {"window": p["window"], "title": p["title"], "lines": p["lines"]} for name, p in case["pages"].items()}
    return args.promptdump, dict(spec, pages=pages, switches=case["switches"], keyUp=case["keyUp"],
                                 readSeconds=READ_SECONDS)


def prompt_for(case: dict, args) -> str:
    binary, spec = request(case, args)
    return subprocess.run([binary], input=json.dumps(spec).encode(), capture_output=True, check=True).stdout.decode()


def screen_block(prompt: str) -> str:
    """The screen text in the prompt, without its fences, and the sentences
    that pair what RAW has with a looked-at window's spelling."""
    pairs = re.findall(r"^RAW's \".*\" is .*\.$", prompt, re.M)
    return "\n".join(pairs + re.findall(r"<screen>\n(.*?)\n</screen>", prompt, re.S))


def spellings(case: dict) -> list[list[str]]:
    """Each `must` as the spellings that count for it."""
    return [[m] if isinstance(m, str) else m for m in case.get("must", [])]


def has(text: str, spelling: str) -> bool:
    """Whether `text` has `spelling` as written, not as part of a longer word or number.

    >>> has("It is on page 2.", "page 2"), has("It is on page 20.", "page 2"), has("Ask Lakshmi's team.", "Lakshmi")
    (True, False, True)
    """
    return re.search(rf"(?<!\w){re.escape(spelling)}(?!\w)", text) is not None


def glanced(case: dict, lines: list[str]) -> dict:
    """The case with `lines`, a page that has nothing to do with it, in every
    window but the one dictated into: nothing is looked up, so nothing must
    be spelled, and every sentence must still be written."""
    target = min(case["switches"], key=lambda s: s["at"])["page"]
    return dict(case, must=[], pages={name: page if name == target else dict(page, lines=lines)
                                      for name, page in case["pages"].items()})


def reach(case: dict, prompt: str) -> float:
    """The share of the spellings some page shows that are in the prompt."""
    block = screen_block(prompt)
    shown = [m for m in spellings(case) if any(has(line, s) for s in m for p in case["pages"].values() for line in p["lines"])]
    return 100 * sum(any(has(block, s) for s in m) for m in shown) / len(shown) if shown else 100.0


def score(case: dict, text: str) -> tuple[float, list[str]]:
    """
    >>> case = {"must": ["ENG-4821", ["Lakshmi", "Lakshmi's"]], "must_not": ["Karan"]}
    >>> score(case, "Lakshmi closed ENG-4821.")
    (100.0, [])
    >>> score(case, "Laxmi closed ENG-4821.")
    (50.0, ['missing Lakshmi'])
    >>> score(case, "Lakshmi and Karan closed ENG-4821.")
    (0.0, ['has Karan'])
    >>> case["expected"] = "Quick update on the release. Lakshmi closed ENG-4821."
    >>> score(case, "Lakshmi closed ENG-4821.")
    (50.0, ["leaves out 'Quick update on the release.'"])
    """
    wrong = [f"has {w}" for w in case.get("must_not", []) if has(text, w)]
    left = [f"leaves out {sentence!r}" for sentence in left_out(case.get("expected", ""), text)]
    if wrong:
        return 0.0, wrong + left
    must = spellings(case)
    missing = [f"missing {m[0]}" for m in must if not any(has(text, s) for s in m)]
    return (100 * (len(must) - len(missing)) / len(must) if must else 100.0) / (2 if left else 1), missing + left


def words(text: str) -> list[str]:
    plain = "".join(c for c in unicodedata.normalize("NFD", text.lower()) if not unicodedata.combining(c))
    return re.findall(r"[a-z0-9]+", plain)


def left_out(expected: str, text: str) -> list[str]:
    """The reference text's sentences that the written text does not have:
    under half of the sentence's longer words are in it. A writer rewords
    freely, so only a sentence that is gone counts, and one too short to
    tell ("Thank you.") never does.

    >>> left_out("Quick summary of the renewal call. Asha wants the annual plan.", "Asha wants the annual plan with us.")
    ['Quick summary of the renewal call.']
    >>> left_out("Asha wants the annual plan. Thank you.", "Asha would like the annual plan.")
    []
    """
    written = set(words(text))
    gone = []
    for sentence in re.split(r"(?<=[.!?])\s+", expected):
        long = [w for w in words(sentence) if len(w) >= 4]
        if len(long) >= 3 and sum(w in written for w in long) < len(long) / 2:
            gone.append(sentence)
    return gone


def added(case: dict, text: str) -> list[str]:
    """The written words that nobody said and a window shows. A hint for
    the reader of the report, not part of the score: a reworded word may be
    on screen too.

    >>> case = {"said": "It fails in test settle replay.", "transcript": "", "expected": "It fails in test_settle_replay.",
    ...         "pages": {"ci": {"lines": ["tests/integration/test_settle.py::test_settle_replay FAILED"]}}}
    >>> added(case, "It fails in tests/integration/test_settle.py::test_settle_replay.")
    ['tests', 'integration']
    """
    said = set(words(case["said"] + " " + case["transcript"] + " " + case["expected"]))
    shown = {w for page in case["pages"].values() for line in page["lines"] for w in words(line)}
    return list(dict.fromkeys(w for w in words(text) if len(w) >= 3 and w not in said and w in shown))


def run(case: dict, round_: int, args) -> dict:
    prompt = prompt_for(case, args)
    # As the app does: asked once more without the field when the field's
    # text changed what was said.
    text, seconds, usage = written(*request(case, args), args.model)
    # The build that wrote the prompt also checks the answer, as in the app.
    text = post(text, args.as_main or args.promptdump, case.get("before", ""), case["transcript"])
    print(f"{case['id']:<28} r{round_} {seconds:5.2f}s  {text[:90]!r}", flush=True)
    return {"id": case["id"], "round": round_, "output": text, "reach": reach(case, prompt),
            "screen_chars": len(screen_block(prompt)), "seconds": round(seconds, 3),
            "usd": usage["writer_usd"], "asked_again": usage.get("asked_again", False)}


def report(cases: list[dict], results: list[dict], judged: dict | None) -> None:
    by_id = {c["id"]: c for c in cases}
    rows = [(by_id[r["id"]], r, *score(by_id[r["id"]], r["output"])) for r in results if r["id"] in by_id]

    def line(name: str, part: list) -> str:
        text = f"{name:<16} {statistics.mean(s for _, _, s, _ in part):5.1f}  reached {statistics.mean(r['reach'] for _, r, _, _ in part):5.1f}"
        if judged:
            text += f"  judge {statistics.mean(judged[key(r)] for _, r, _, _ in part):5.1f}"
        return f"{text}  ({len(part)} calls"

    for cat in sorted({case["cat"] for case, _, _, _ in rows}):
        print(line(cat, [row for row in rows if row[0]["cat"] == cat]) + ")")
    seconds = sorted(r["seconds"] for _, r, _, _ in rows)
    print(line("all", rows) + f", writer p50 {statistics.median(seconds):.2f}s p90 {seconds[math.ceil(len(seconds) * 0.9) - 1]:.2f}s, "
          f"screen text at most {max(r['screen_chars'] for _, r, _, _ in rows)} characters, ${sum(r['usd'] for _, r, _, _ in rows):.4f})")
    short = extra = 0
    for case, r, s, why in rows:
        screen = added(case, r["output"])
        short += any(w.startswith("leaves out") for w in why)
        extra += bool(screen)
        why = why + ([f"adds {' '.join(screen)}?"] if screen else [])
        if why or (judged and judged[key(r)] < 90):
            judge = f", judge {judged[key(r)]}" if judged else ""
            print(f"  {key(r)}: {s:.0f}{judge} ({', '.join(why) or 'nothing measured'}; reached {r['reach']:.0f}) {r['output']!r}")
    print(f"{short} of {len(rows)} calls leave out a sentence; {extra} may add screen words (read them above)")


def key(result: dict) -> str:
    return f"{result['id']}.{result['round']}"


def packet(cases: list[dict], results: list[dict]) -> None:
    """One JSON line per call: what was said and heard, where each spelling
    stood on screen, and what was written. The pages themselves stay out:
    the judge scores the text, and a long page is thousands of lines."""
    by_id = {c["id"]: c for c in cases}
    for r in results:
        case = by_id[r["id"]]
        target = sorted(case["switches"], key=lambda s: s["at"])[0]["page"]
        shown = [{"spelling": spelling, "on_screen_in": window, "line": line} for spelling, window, line in dict.fromkeys(
            (m[0], f"{page['app']}: {page['title']}", line)
            for m in spellings(case) for name, page in case["pages"].items() if name != target
            for line in page["lines"] if has(line, m[0]))][:12]
        print(json.dumps({"key": key(r), "dictated_into": f"{case['app']}: {case['window']}",
                          "field_before_cursor": case.get("before", ""), "said": case["said"],
                          "heard_by_speech_model": case["transcript"], "looked_up_on_screen": shown,
                          "on_screen_but_not_said": case.get("must_not", []),
                          "a_careful_editor_would_write": case["expected"], "written": r["output"]},
                         ensure_ascii=False))


def retime(case: dict, audio_seconds: float) -> None:
    """Stretches the case's clock to the clip: key-up comes half a second
    after the last word. A switch in the last 1.5 s keeps its distance from
    key-up, and each one before keeps its place in the time before those,
    so the switches stay in order when the clip is shorter than the case.

    >>> case = {"keyUp": 10.0, "switches": [{"at": 0, "page": "a"}, {"at": 4.25, "page": "b"}, {"at": 9.0, "page": "c"}]}
    >>> retime(case, 14.5)
    >>> case["keyUp"], [s["at"] for s in case["switches"]]
    (15.0, [0.0, 6.8, 14.0])
    >>> case = {"keyUp": 10.0, "switches": [{"at": 0, "page": "a"}, {"at": 8.4, "page": "b"}, {"at": 8.5, "page": "c"}]}
    >>> retime(case, 4.5)
    >>> case["keyUp"], [s["at"] for s in case["switches"]]
    (5.0, [0.0, 3.5, 3.5])
    """
    key_up = round(audio_seconds + 0.5, 1)
    before, after = case["keyUp"] - 1.5, max(0.0, key_up - 1.5)
    for index, switch in enumerate(case["switches"]):
        left = case["keyUp"] - switch["at"]
        at = round(max(after, key_up - left) if left <= 1.5 else switch["at"] * after / before, 1)
        # The window in front at key-down stays the first, also in a clip shorter than 1.5 s.
        switch["at"] = max(at, 0.1) if index and switch["at"] > 0 else at
    case["keyUp"] = key_up


def hear(spec: dict, cases: list[dict]) -> None:
    """Fills `transcript` where a case has none: OpenAI TTS speaks `said` in
    the case's voice, and the clip streams to STT-3.7 Realtime the way the
    app streams the microphone (stt37.py), without keyterms. The case's
    clock is then set by the clip's length (`retime`)."""
    import asyncio

    from make_assets import ASSETS, VOICE_NAMES, ffmpeg, tts
    from stt37 import transcribe
    ASSETS.mkdir(exist_ok=True)
    for case in cases:
        if case.get("transcript"):
            continue
        name = f"windows_{case['id']}"
        wav = ASSETS / f"{name}.wav"
        tts(case["said"], spec["voices"][case["voice"]], VOICE_NAMES[case["voice"]], wav)
        ffmpeg("-i", wav.as_posix(), "-ar", "16000", "-ac", "1", "-c:a", "flac", (ASSETS / f"{name}.flac").as_posix())
        wav.unlink()
        started = time.monotonic()
        heard = asyncio.run(transcribe(name, [], "en", "balanced"))
        case["transcript"] = heard["transcript"]
        print(f"{case['id']:<28} {heard['audio_seconds']:5.1f}s of {case['keyUp']}s  {heard['transcript']}", flush=True)
        retime(case, heard["audio_seconds"])
        (HERE / "windows_cases.json").write_text(json.dumps(spec, indent=1, ensure_ascii=False) + "\n")
        # Free tier: 5 new streams a minute.
        time.sleep(max(0, 12.5 - (time.monotonic() - started)))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--model", default="gpt-6-luna")
    ap.add_argument("--promptdump", default=str(HERE.parent / "promptdump" / "promptdump"))
    ap.add_argument("--as-main", help="main's promptdump: score the app before windows and tabs were read")
    ap.add_argument("--only", nargs="*", default=[], help="case id prefixes")
    ap.add_argument("--reach", action="store_true")
    ap.add_argument("--report", action="store_true")
    ap.add_argument("--packet", action="store_true")
    ap.add_argument("--judge")
    ap.add_argument("--hear", action="store_true")
    ap.add_argument("--held-out", action="store_true", help="the cases kept out of prompt tuning, instead of the others")
    ap.add_argument("--glance", action="store_true", help="looked-at windows show the spec's unrelated page")
    args = ap.parse_args()
    spec = json.loads((HERE / "windows_cases.json").read_text())
    cases = [c for c in spec["cases"] if not args.only or c["id"].startswith(tuple(args.only))]
    if args.hear:
        return hear(spec, cases)
    out = HERE / "results" / f"{args.label}.windows.json"
    saved = json.loads(out.read_text()) if args.report or args.packet or args.judge else {}
    # A saved run is read with the cases it ran, held out or not.
    ran = {r["id"] for r in saved.get("results", [])}
    cases = [c for c in cases if (c["id"] in ran if saved else c.get("held_out", False) == args.held_out)]
    if args.glance or saved.get("glance"):
        cases = [glanced(c, spec["glance"]) for c in cases if len(c["pages"]) > 1]
    if not cases:
        raise SystemExit("no case matches")
    if args.reach:
        reached = {c["id"]: reach(c, prompt_for(c, args)) for c in cases}
        for cat in sorted({c["cat"] for c in cases}):
            print(f"{cat:<16} {statistics.mean(reached[c['id']] for c in cases if c['cat'] == cat):5.1f}")
        print(f"{'all':<16} {statistics.mean(reached.values()):5.1f}  ({len(cases)} cases)")
        for case in cases:
            if reached[case["id"]] < 100:
                block = screen_block(prompt_for(case, args))
                print(f"  {case['id']}: {reached[case['id']]:.0f}, not in the prompt: "
                      f"{[m[0] for m in spellings(case) if not any(has(block, s) for s in m)]}, "
                      f"{len(block)} characters of screen text")
        return
    if saved:
        results = [r for r in saved["results"] if r["id"] in {c["id"] for c in cases}]
        if args.packet:
            return packet(cases, results)
        return report(cases, results, json.loads(Path(args.judge).read_text()) if args.judge else None)
    jobs = [(c, r) for r in range(args.rounds) for c in cases]
    print(f"{len(jobs)} calls on {args.model}")
    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        results = list(pool.map(lambda job: run(job[0], job[1], args), jobs))
    results.sort(key=lambda r: (r["round"], r["id"]))
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps({"label": args.label, "model": args.model, "as_main": bool(args.as_main),
                               "glance": bool(args.glance), "results": results}, indent=1, ensure_ascii=False))
    report(cases, results, None)


if __name__ == "__main__":
    main()
