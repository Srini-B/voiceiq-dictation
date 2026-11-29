#!/usr/bin/env python3
"""Where dictations start next to text already in the field (linebreak_cases.json).

Each case is a dictation into a field that holds text: a mail after its
greeting, a note under its title, a chat message, a code comment, a search
box. The app's own prompt (eval/promptdump) goes to the LLM Gateway, and the
reply goes through the app's own parsing, post-processing and fitting
(promptdump's "reply" mode: PromptV1.dictationAnswer, then
SurroundingText.fitted for the case's field kind), so each result is the
field as it reads after the insert.

Score per call, from the start that went in (same line, new line, new
paragraph): 100 when the case accepts it; 60 when it is on the same line
where a break was wanted (a missing break); 0 for a line break the case does
not accept (a wrong break); 70 for the other break where only one kind of
break is accepted. The report lists every miss; --packet prints the cases for
the judge (Claude Fable 5.2), who scores the field text itself.

Usage:
  linebreak.py LABEL [--rounds 3] [--model gpt-6-luna] [--promptdump PATH] [--schema app|text] [--prompt-from PATH]
  linebreak.py LABEL --report            # scores results/LABEL.linebreak.json again
  linebreak.py LABEL --packet            # JSON lines for the judge
  linebreak.py LABEL --judge FILE        # the judge's {key: score} beside the placement score
--schema text --prompt-from MAIN_PROMPTDUMP sends main's prompt and answer
schema (no "start"), to compare; the reply is still read and fitted by this
build. Needs ASSEMBLYAI_API_KEY.
"""
import argparse
import concurrent.futures
import json
import statistics
import subprocess
import time
from pathlib import Path

from writer import SCHEMA, call

HERE = Path(__file__).parent
TEXT_ONLY = {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"],
             "additionalProperties": False}


def started(case: dict, inserted: str) -> str:
    """The start that went in: what the insert put before the first word."""
    gap = inserted[:len(inserted) - len(inserted.lstrip())]
    breaks = gap.count("\n")
    return "same line" if breaks == 0 else "new line" if breaks == 1 else "new paragraph"


def placement(case: dict, start: str) -> int:
    """
    >>> placement({"accept": ["new paragraph"]}, "new paragraph")
    100
    >>> placement({"accept": ["new paragraph"]}, "same line")
    60
    >>> placement({"accept": ["new paragraph"]}, "new line")
    70
    >>> placement({"accept": ["same line"]}, "new line")
    0
    >>> placement({"accept": ["same line", "new paragraph"]}, "new line")
    0
    """
    accept = case["accept"]
    if start in accept:
        return 100
    if start == "same line":
        return 60
    if "same line" in accept:
        return 0
    return 70


def run(case: dict, round_: int, args) -> dict:
    request = {"app": case["app"], "window": case["window"], "page": case.get("page"),
               "before": case["before"], "after": case["after"], "transcript": case["transcript"],
               "screenText": ["\n".join(filter(None, [case["window"], case["before"], case["after"]]))]}
    prompt = subprocess.run([args.prompt_from or args.promptdump], input=json.dumps(request).encode(), capture_output=True,
                            check=True).stdout.decode()
    schema = SCHEMA if args.schema == "app" else TEXT_ONLY
    for attempt in range(6):
        try:
            _, seconds, usage = call(prompt, args.model, "none" if args.model.startswith("gpt-6") else None,
                                     "gateway", schema=schema)
            break
        except RuntimeError as error:  # the gateway's per-minute limit, after writer.call's own retries
            if not str(error).startswith("429") or attempt == 5:
                raise
            time.sleep(20)
    post = {"reply": usage["content"], "before": case["before"], "after": case["after"],
            "transcript": case["transcript"], "kind": case["kind"]}
    out = json.loads(subprocess.run([args.promptdump], input=json.dumps(post).encode(), capture_output=True,
                                    check=True).stdout.decode())
    start = started(case, out["inserted"])
    print(f"{case['id']:<30} r{round_} {seconds:5.2f}s asked={out['start']:<13} went in={start:<13} "
          f"{out['inserted'][:60]!r}", flush=True)
    return {"id": case["id"], "round": round_, "asked": out["start"], "start": start, "text": out["text"],
            "inserted": out["inserted"], "field": out["field"], "seconds": round(seconds, 3),
            "score": placement(case, start), "usd": usage["writer_usd"], "reply": usage["content"]}


def percentile(values: list, p: float) -> float:
    values = sorted(values)
    return values[min(len(values) - 1, int(round(p * (len(values) - 1))))]


def report(label: str, cases: dict, results: list) -> None:
    wrong = [r for r in results if r["start"] != "same line" and r["start"] not in cases[r["id"]]["accept"]]
    missing = [r for r in results if r["start"] == "same line" and "same line" not in cases[r["id"]]["accept"]]
    for r in results:
        if r["score"] < 100:
            c = cases[r["id"]]
            print(f"  miss r{r['round']} {r['id']}: asked {r['asked']}, went in {r['start']}, "
                  f"accepts {c['accept']}: {r['field'][-90:]!r}")
    seconds = [r["seconds"] for r in results]
    by_cat: dict = {}
    for r in results:
        by_cat.setdefault(cases[r["id"]]["cat"], []).append(r["score"])
    cats = ", ".join(f"{k} {statistics.mean(v):.1f}" for k, v in sorted(by_cat.items()))
    print(f"{label}: placement {statistics.mean(r['score'] for r in results):.1f} over {len(results)} calls "
          f"({cats}); wrong breaks {len(wrong)}, missing breaks {len(missing)}; writer p50 "
          f"{statistics.median(seconds):.2f}s p90 {percentile(seconds, 0.9):.2f}s; "
          f"${sum(r['usd'] for r in results):.4f}")


def packet(cases: dict, results: list) -> None:
    for r in results:
        c = cases[r["id"]]
        print(json.dumps({"key": f"{r['id']}#{r['round']}", "app": c["app"], "window": c["window"],
                          "field_kind": c["kind"], "before_cursor": c["before"], "after_cursor": c["after"],
                          "spoken": c["transcript"], "field_after_insert": r["field"]}, ensure_ascii=False))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--model", default="gpt-6-luna")
    ap.add_argument("--schema", choices=["app", "text"], default="app")
    ap.add_argument("--promptdump", default=str(HERE.parent / "promptdump" / "promptdump"))
    ap.add_argument("--prompt-from", help="another build's promptdump for the prompt only, such as main's")
    ap.add_argument("--report", action="store_true")
    ap.add_argument("--packet", action="store_true")
    ap.add_argument("--judge")
    args = ap.parse_args()
    cases = {c["id"]: c for c in json.loads((HERE / "linebreak_cases.json").read_text())["cases"]}
    out = HERE / "results" / f"{args.label}.linebreak.json"
    if args.report or args.packet or args.judge:
        results = json.loads(out.read_text())
        if args.packet:
            return packet(cases, results)
        report(args.label, cases, results)
        if args.judge:
            judged = json.loads(Path(args.judge).read_text())
            missing = [f"{r['id']}#{r['round']}" for r in results if f"{r['id']}#{r['round']}" not in judged]
            scores = [judged[f"{r['id']}#{r['round']}"] for r in results if f"{r['id']}#{r['round']}" in judged]
            print(f"judged {statistics.mean(scores):.1f} over {len(scores)} calls"
                  + (f"; still waiting for {missing}" if missing else ""))
        return
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        jobs = [pool.submit(run, c, r + 1, args) for r in range(args.rounds) for c in cases.values()]
        results = [job.result() for job in jobs]
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps(results, indent=1, ensure_ascii=False))
    report(args.label, cases, results)


if __name__ == "__main__":
    main()
