#!/usr/bin/env python3
"""Rewrite where it is welcome, the speaker's words where they must stay (fidelity_cases.json).

Each case is a transcript with the place, the screen's text and the field's
text the app would send. The app's own prompt (eval/promptdump) goes to the
LLM Gateway, the reply goes through the app's own parsing and post-processing
(promptdump's "reply" mode), and the inserted text is checked against the
case. Sets are scored apart, because turning rewriting down raises "keep" and
lowers "rewrite": "rewrite", "keep", "heldout", "continuation",
"dictionary", "spelling" and "control" (see the cases file's "about").

The Dictionary goes in as the app sends it: every term, the user's own
words first, then auto-learned ones, newest first. --cap 100 sends what
0.8.0 and main before the fix sent (the first 100 ranked terms). The
"control" set says real names and ordinary words that sound like Dictionary
terms, which must stay.

Usage:
  fidelity.py LABEL [--rounds 3] [--model gpt-6-luna] [--sets keep rewrite] [--cap N]
              [--promptdump PATH]
  fidelity.py LABEL --report
  fidelity.py LABEL --packet > packet.jsonl      # for the judge: one line per case and round
  fidelity.py LABEL --judge results/LABEL.fidelity.judge.json   # judged score per set
Writes results/LABEL.fidelity.json. Needs ASSEMBLYAI_API_KEY.
"""
import argparse
import concurrent.futures
import json
import re
import subprocess
from pathlib import Path

from writer import written

HERE = Path(__file__).parent
FILLERS = {"um", "uh", "uhm", "erm", "hmm", "like", "so", "you", "know", "okay", "yeah", "basically", "actually"}
DIGITS = {"one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
          "nine": "9", "ten": "10", "twenty": "20", "thirty": "30", "sixty": "60", "number": ""}


def words(text: str) -> list[str]:
    out = []
    for w in re.findall(r"[\w']+", text.lower().replace("\u2019", "'")):
        w = DIGITS.get(w, w)
        if w:
            out.append(w)
    return out


def dropped(spoken: str, written: str) -> list[str]:
    """Spoken words (fillers aside) the written text lacks, in any order.

    >>> dropped("Remove the question number 5, uh, now.", "Remove question 5 now.")
    ['the']
    >>> dropped("Reword question 8 into something like this", "This")
    ['reword', 'question', '8', 'into', 'something']
    """
    have = set(words(written))
    return [w for w in words(spoken) if w not in FILLERS and w not in have]


def present(phrase, text: str) -> bool:
    """A phrase, or any one of a list of phrases, appears in the text (case and curly quotes ignored).

    >>> present(["at 4", "at four"], "Thursday at 4.")
    True
    >>> present("Hi Dana,", "Hi Dana,\\n\\nThanks")
    True
    >>> present("move", "movement")
    False
    >>> present("um", "the number")
    False
    """
    if isinstance(phrase, list):
        return any(present(p, text) for p in phrase)
    norm = lambda s: re.sub(r"\s+", " ", s.replace("\u2019", "'").lower())
    edge = lambda c: r"\b" if c.isalnum() else ""
    p = norm(phrase)
    # A phrase that starts with a word matches whole words (a plural "s"
    # allowed: "400" finds "400s"); one that starts with a mark ("[10") stays
    # a prefix, so it also finds "[101]".
    end = "s?" + edge(p[-1:]) if p[:1].isalnum() else ""
    return re.search(edge(p[:1]) + re.escape(p) + end, norm(text)) is not None


def misses(case: dict, inserted: str, field: str = "") -> list[str]:
    """What the inserted text gets wrong; empty when the case passes.

    >>> misses({"must": ["question 5"], "must_not": ["Harbor"], "transcript": "x"}, "Which list: Harbor's?")
    ['missing question 5', 'has Harbor']
    >>> misses({"start": "lower", "transcript": "x"}, " the provider")
    []
    """
    out = [f"missing {p if isinstance(p, str) else ' / '.join(p)}" for p in case.get("must", [])
           if not present(p, inserted)]
    out += [f"has {p}" for p in case.get("must_not", []) if present(p, inserted)]
    out += [f"missing exact {p}" for p in case.get("must_case", []) if p not in inserted]
    out += [f"field missing {p}" for p in case.get("field_must", []) if not present(p, field)]
    out += [f"field has {p}" for p in case.get("field_must_not", []) if present(p, field)]
    if "max_dropped" in case:
        lost = dropped(case["transcript"], inserted)
        if len(lost) > case["max_dropped"]:
            out.append(f"dropped {' '.join(lost)}")
    marker = r"\s*(\d+[.)]|\[\d+\]|[-*\u2022])\s"
    if (case.get("before") or case.get("before_ref")) and re.match(marker, inserted) and not re.match(marker, case["transcript"]):
        out.append("added a list marker")
    first = next((c for c in inserted if c.isalpha()), "")
    if case.get("start") == "lower" and first.isupper() or case.get("start") == "upper" and first.islower():
        out.append(f"starts {first}")
    lines = inserted.strip().count("\n") + 1
    if lines < case.get("lines", 0) or lines > case.get("lines_max", lines):
        out.append("layout")
    return out


def dictionary(spec: dict, cap: int | None) -> list[str]:
    """The terms the app sends, in DictionaryStore.ranked() order: the user's
    words, then auto-learned ones, each newest first (listed oldest first in the file)."""
    terms = list(reversed(spec["manual"])) + [term for term, _ in reversed(spec["auto"])]
    return terms[:cap] if cap else terms


def request(case: dict, spec: dict, terms: list[str]) -> dict:
    screen = spec["screens"][case["screen_ref"]] if "screen_ref" in case else case.get("screen", [])
    before = "\n".join(spec["screens"][case["before_ref"]][2:-1]) + "\n" if "before_ref" in case \
        else case.get("before", "")
    # A case with its own "terms" stands for a user whose Dictionary holds only those.
    req = {"app": case["app"], "window": case["window"], "transcript": case["transcript"], "vocabulary": case.get("terms", terms),
           "screenText": ["\n".join([case["window"]] + screen)]}
    if before:
        req["before"] = before
    return req


def run(case: dict, round_: int, req: dict, args) -> dict:
    _, seconds, usage = written(args.promptdump, req, args.model)
    post = {"reply": usage["content"], "before": req.get("before", ""), "after": "", "transcript": case["transcript"],
            "vocabulary": req["vocabulary"]}
    if usage.get("as_heard"):  # the tidied transcript goes in fitted, without the writer's post-processing
        post["asHeard"] = True
    out = json.loads(subprocess.run([args.promptdump], input=json.dumps(post).encode(), capture_output=True,
                                    check=True).stdout.decode())
    return {"id": case["id"], "set": case["set"], "round": round_, "inserted": out["inserted"],
            "field": out["field"], "misses": misses(case, out["inserted"], out["field"]), "seconds": round(seconds, 3), "usd": usage["writer_usd"],
            "asked_again": usage.get("asked_again", False), "as_heard": usage.get("as_heard", False), "reply": usage["content"],
            "prompt_chars": len(subprocess.run([args.promptdump], input=json.dumps(req).encode(), capture_output=True,
                                               check=True).stdout)}


def report(results: list, judged: dict | None = None) -> None:
    for r in sorted(results, key=lambda r: (r["id"], r["round"])):
        if r["misses"]:
            print(f"  {r['id']:<4} r{r['round']}  {'; '.join(r['misses'])}  | {r['inserted'][:110]!r}")
    for name in ["rewrite", "keep", "heldout", "continuation", "dictionary", "spelling", "control"]:
        rows = [r for r in results if r["set"] == name]
        if rows:
            line = (f"{name:<13} checks {100 * sum(not r['misses'] for r in rows) / len(rows):5.1f}  ({len(rows)} calls, "
                    f"asked again {sum(r.get('asked_again', False) for r in rows)})")
            if judged:
                scores = [judged[f"{r['id']}#{r['round']}"] for r in rows if f"{r['id']}#{r['round']}" in judged]
                line += f"   judged {sum(scores) / len(scores):5.1f} ({len(scores)})" if scores else ""
            print(line)
    secs = sorted(r["seconds"] for r in results)
    print(f"writer p50 {secs[len(secs) // 2]:.2f}s p90 {secs[int(len(secs) * .9)]:.2f}s, "
          f"${sum(r['usd'] for r in results):.4f}, prompt {max(r['prompt_chars'] for r in results)} chars max")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--model", default="gpt-6-luna")
    ap.add_argument("--sets", nargs="*")
    ap.add_argument("--cap", type=int)
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--promptdump", default=str(HERE.parent / "promptdump" / "promptdump"))
    ap.add_argument("--report", action="store_true")
    ap.add_argument("--packet", action="store_true")
    ap.add_argument("--judge")
    args = ap.parse_args()
    spec = json.loads((HERE / "fidelity_cases.json").read_text())
    cases = {c["id"]: c for c in spec["cases"] if not args.sets or c["set"] in args.sets}
    out = HERE / "results" / f"{args.label}.fidelity.json"
    if args.packet:
        for r in json.loads(out.read_text())["results"]:
            c = cases[r["id"]]
            print(json.dumps({"key": f"{r['id']}#{r['round']}", "set": c["set"], "app": c["app"],
                              "window": c["window"], "screen": c.get("screen") or spec["screens"].get(c.get("screen_ref"), []),
                              "before": request(c, spec, [])["before"] if ("before" in c or "before_ref" in c) else "",
                              "transcript": c["transcript"],
                              "written": r["inserted"]}, ensure_ascii=False))
        return
    if args.report or args.judge:
        results = json.loads(out.read_text())["results"]
        for r in results:  # the checks as the cases file has them now
            r["misses"] = misses(cases[r["id"]], r["inserted"], r.get("field", ""))
        report(results, json.loads(Path(args.judge).read_text()) if args.judge else None)
        return
    terms = dictionary(spec["dictionary"], args.cap)
    jobs = [(c, r, request(c, spec, terms)) for r in range(args.rounds) for c in cases.values()]
    print(f"{len(jobs)} calls on {args.model}, {len(terms)} terms")
    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        results = list(pool.map(lambda job: run(*job, args), jobs))
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps({"label": args.label, "model": args.model, "cap": args.cap, "results": results}, indent=1, ensure_ascii=False))
    report(results)


if __name__ == "__main__":
    main()
