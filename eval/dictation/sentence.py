#!/usr/bin/env python3
"""Whether a dictation continues the sentence before the cursor or starts a new one (sentence_cases.json).

Each case is a field whose text before the cursor has no closing punctuation,
and a transcript. Most fields end in a word that may or may not need more
after it ("we need to", "Yes, I will"), and most transcripts are as the
transcriber writes them, with a capital first letter and a period. The
"lower" set has lowercase transcripts after a finished clause. The app's
own prompt (eval/promptdump) goes to the LLM Gateway, and the reply goes
through the app's own parsing, post-processing and fitting (promptdump's
"reply" mode), so each result is the field as it reads after the insert.

A call is right when the field reads as the case wants. "new sentence": a
sentence end goes in before the dictation, and the dictation keeps its
capital. "continues": none does (a comma may), and the first word is
lowercase unless the case keeps its capital (a name). Either way every
spoken word is there and no line break goes in.

Usage:
  sentence.py LABEL [--rounds 5] [--model gpt-6-luna] [--promptdump PATH] [--prompt-from PATH] [--sets gate held]
  sentence.py LABEL --report     # scores results/LABEL.sentence.json again
--prompt-from MAIN_PROMPTDUMP sends main's prompt, to compare; the reply is
still read and fitted by --promptdump's build. Needs ASSEMBLYAI_API_KEY.
"""
import argparse
import concurrent.futures
import json
import re
import subprocess
import time
from pathlib import Path

from writer import call

HERE = Path(__file__).parent
DIGITS = {"one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
          "nine": "9", "ten": "10"}


def words(text: str) -> list[str]:
    return [DIGITS.get(w, w) for w in re.findall(r"[\w']+", text.lower().replace("\u2019", "'"))]


def dropped(spoken: str, written: str) -> list[str]:
    """The spoken words the written text lacks, matched in order.

    >>> dropped("The design team at three.", " three")
    ['the', 'design', 'team', 'at']
    >>> dropped("See you there at nine.", ". See you there at 9")
    []
    """
    have, missing, at = words(written), [], 0
    for word in words(spoken):
        try:
            at = have.index(word, at) + 1
        except ValueError:
            missing.append(word)
    return missing


def right(case: dict, inserted: str) -> bool:
    """
    >>> right({"want": "new sentence", "transcript": "Thanks."}, ". Thanks.")
    True
    >>> right({"want": "new sentence", "transcript": "Thanks."}, " thanks.")
    False
    >>> right({"want": "new sentence", "transcript": "Thanks."}, ". thanks.")
    False
    >>> right({"want": "continues", "transcript": "Call the venue."}, " call the\\nvenue")
    False
    >>> right({"want": "continues", "transcript": "Call the venue."}, " call the venue")
    True
    >>> right({"want": "continues", "transcript": "Call the venue."}, " Call the venue")
    False
    >>> right({"want": "continues", "transcript": "Alice tomorrow.", "capital": True}, " Alice tomorrow")
    True
    >>> right({"want": "continues", "transcript": "The design team at three."}, " three")
    False
    >>> right({"want": "continues", "transcript": "because the tests pass now"}, ", because the tests pass now")
    True
    >>> right({"want": "continues", "transcript": "because the tests pass now"}, "; because the tests pass now")
    False
    """
    text = inserted.lstrip()
    if "\n" in inserted or dropped(case["transcript"], inserted):
        return False
    stop = text[:1] in (".", "!", "?")
    first = re.search(r"[^\W\d_]", text)
    if first is None:
        return False
    if case["want"] == "new sentence":
        return stop and not first.group().islower()
    return text[:1] not in (".", "!", "?", ";", ":", "…") and (first.group().islower() or bool(case.get("capital")))


def run(case: dict, round_: int, args) -> dict:
    request = {"app": "Notes", "window": "Notes", "before": case["before"], "after": "",
               "transcript": case["transcript"], "screenText": ["Notes\n" + case["before"]]}
    prompt = subprocess.run([args.prompt_from or args.promptdump], input=json.dumps(request).encode(),
                            capture_output=True, check=True).stdout.decode()
    for attempt in range(6):
        try:
            _, seconds, usage = call(prompt, args.model, "none" if args.model.startswith("gpt-6") else None, "gateway")
            break
        except RuntimeError as error:  # the gateway's per-minute limit, after writer.call's own retries
            if not str(error).startswith("429") or attempt == 5:
                raise
            time.sleep(20)
    post = {"reply": usage["content"], "before": case["before"], "after": "", "transcript": case["transcript"],
            "kind": "document"}
    out = json.loads(subprocess.run([args.promptdump], input=json.dumps(post).encode(), capture_output=True,
                                    check=True).stdout.decode())
    return {"id": case["id"], "round": round_, "inserted": out["inserted"], "field": out["field"],
            "right": right(case, out["inserted"]), "dropped": dropped(case["transcript"], out["inserted"]),
            "seconds": round(seconds, 3), "usd": usage["writer_usd"], "reply": usage["content"]}


def report(label: str, cases: dict, results: list) -> None:
    for case in cases.values():
        rows = [r for r in results if r["id"] == case["id"]]
        if not rows:
            continue
        fields: dict = {}
        for r in rows:
            fields[r["field"]] = fields.get(r["field"], 0) + 1
        shown = "; ".join(f"{n}× {field!r}" for field, n in sorted(fields.items(), key=lambda kv: -kv[1]))
        print(f"{case['id']:<5}{case['set']:<8}{case['want']:<13}{sum(r['right'] for r in rows)}/{len(rows)}  {shown}")
    for want in ("new sentence", "continues"):
        rows = [r for r in results if cases[r["id"]]["want"] == want]
        sets = ", ".join(
            f"{name} {sum(r['right'] for r in rows if cases[r['id']]['set'] == name)}/"
            f"{sum(cases[r['id']]['set'] == name for r in rows)}"
            for name in dict.fromkeys(c["set"] for c in cases.values())
            if any(cases[r["id"]]["set"] == name for r in rows))
        print(f"{label} {want}: right {sum(r['right'] for r in rows)}/{len(rows)} ({sets}); "
              f"spoken words missing in {sum(bool(r['dropped']) for r in rows)}")
    seconds = sorted(r["seconds"] for r in results)
    print(f"{label}: writer p50 {seconds[len(seconds) // 2]:.2f}s p90 "
          f"{seconds[min(len(seconds) - 1, int(round(0.9 * (len(seconds) - 1))))]:.2f}s; "
          f"${sum(r['usd'] for r in results):.4f}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--model", default="gpt-6-luna")
    ap.add_argument("--promptdump", default=str(HERE.parent / "promptdump" / "promptdump"))
    ap.add_argument("--prompt-from", help="another build's promptdump for the prompt only, such as main's")
    ap.add_argument("--sets", nargs="*", help="only these sets of cases, such as gate")
    ap.add_argument("--report", action="store_true")
    args = ap.parse_args()
    cases = {c["id"]: c for c in json.loads((HERE / "sentence_cases.json").read_text())["cases"]}
    out = HERE / "results" / f"{args.label}.sentence.json"
    if args.report:
        report(args.label, cases, json.loads(out.read_text()))
        return
    chosen = [c for c in cases.values() if not args.sets or c["set"] in args.sets]
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        jobs = [pool.submit(run, c, r + 1, args) for r in range(args.rounds) for c in chosen]
        results = [job.result() for job in jobs]
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps(results, indent=1, ensure_ascii=False))
    report(args.label, cases, results)


if __name__ == "__main__":
    main()
