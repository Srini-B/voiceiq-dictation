#!/usr/bin/env python3
"""Raw vs RNNoise WER per stratum and noise, from transcribe.py's results.

English strata are scored by WER, Tamil and Tamil-English by CER (scripts
and loanword spellings vary), each after eval/hard-audio/wer.py's
normalisation. Prints pooled error rates, per-clip wins and losses, the
realtime tail and batch turnaround, and the billed cost.
Usage: score.py realtime|batch
"""
import json
import re
import statistics
import sys
import unicodedata
from collections import defaultdict
from pathlib import Path

import jiwer

from make_set import OUT

sys.path.insert(0, str(Path(__file__).parent.parent / "dictation"))
from score import spelled_numbers_as_digits  # noqa: E402

PRICE_PER_HOUR = {"realtime": 0.30, "batch": 0.21}


def norm(text: str) -> str:
    # eval/hard-audio/wer.py's normalisation (that module needs the judge's data files).
    text = unicodedata.normalize("NFKC", text).lower().replace("’", "'")
    text = re.sub(r"(?<=\d),(?=\d{3})", "", text)
    text = "".join(ch if ch in "'%$₹" or unicodedata.category(ch)[0] not in "PS" else " " for ch in text)
    text = re.sub(r"\s'|'\s", " ", text)
    return " ".join(spelled_numbers_as_digits(text.split()))


def rate(stratum: str, refs: list[str], hyps: list[str]) -> float:
    return (jiwer.cer if stratum in ("ta", "ta_en") else jiwer.wer)(refs, hyps)


def main() -> None:
    mode = sys.argv[1]
    spec = json.loads((OUT / "set.json").read_text())
    results = json.loads((OUT / "results" / f"{mode}.json").read_text())
    pooled = defaultdict(lambda: {"raw": ([], []), "rnn": ([], [])})
    wins = defaultdict(lambda: [0, 0, 0])  # better, worse, same (rnn vs raw)
    missing = 0
    for clip in spec["clips"]:
        ref = norm(clip["ref"])
        for cond in spec["conditions"]:
            pair = {v: results.get(f"{clip['id']}__{cond}__{v}") for v in ("raw", "rnn")}
            # A pair missing either take is left out of both, so a failed
            # transcription never counts as a 100% error for one side.
            if None in pair.values():
                missing += 1
                continue
            texts = {v: norm(r["text"]) for v, r in pair.items()}
            for variant in ("raw", "rnn"):
                for key in ((clip["stratum"], cond), (clip["stratum"], "all")):
                    pooled[key][variant][0].append(ref)
                    pooled[key][variant][1].append(texts[variant])
            a, b = (rate(clip["stratum"], [ref], [texts[v]]) for v in ("raw", "rnn"))
            w = wins[(clip["stratum"], cond)]
            w[0 if b < a else 1 if b > a else 2] += 1
    print(f"{mode}: {'stratum':<8}{'noise':<9}{'raw':>8}{'rnnoise':>9}  rnn better/worse/same")
    for key in sorted(pooled):
        stratum, cond = key
        raw, rnn = (rate(stratum, *pooled[key][v]) for v in ("raw", "rnn"))
        metric = "CER" if stratum in ("ta", "ta_en") else "WER"
        w = wins.get(key)
        tally = f"  {w[0]}/{w[1]}/{w[2]}" if w else ""
        print(f"{metric:<6}{stratum:<8}{cond:<9}{raw:>8.1%}{rnn:>9.1%}{tally}")
    for variant in ("raw", "rnn"):
        rows = [r for k, r in results.items() if k.endswith(f"__{variant}")]
        timing = "tail" if mode == "realtime" else "turnaround"
        values = sorted(r[timing] for r in rows if r.get(timing) is not None)
        if values:
            p90 = values[int(0.9 * (len(values) - 1))]
            print(f"{variant}: {timing} median {statistics.median(values):.2f} s, p90 {p90:.2f} s over {len(values)}")
    models = defaultdict(int)
    for r in results.values():
        models[r.get("model")] += 1
    billed = sum(r.get("billed_seconds") or 0 for r in results.values())
    print(f"models: {dict(models)}; billed {billed / 3600:.2f} h = ${billed / 3600 * PRICE_PER_HOUR[mode]:.2f}"
          f"; pairs left out (a take missing): {missing}")


if __name__ == "__main__":
    main()
