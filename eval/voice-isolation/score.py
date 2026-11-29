#!/usr/bin/env python3
"""WER and latency, Voice isolation on vs off, from the recorded takes.

Usage: score.py CLIPS/references.json OFF.json ON.json [takes.jsonl]
OFF.json and ON.json are OnDeviceEval outputs ({"texts": {id: text}}) for
the app's recordings of each clip with the setting off and on; the same
on-device model transcribes both, so only the capture differs. A clip with
no transcript in a condition is scored as an empty transcript there.
takes.jsonl, one object per dictation: {"id", "vp": bool, "capture_start_ms",
"first_buffer_ms", "frames", "failed": bool}, read from the app's log.
"""
import json
import re
import statistics
import sys
from collections import defaultdict

from pathlib import Path

import jiwer

sys.path.insert(0, str(Path(__file__).parent.parent / "dictation"))
from score import spelled_numbers_as_digits  # noqa: E402


def norm(text: str) -> str:
    # Spoken numbers and digits count the same ("eleven percent" = "11%").
    text = text.lower().replace("’", "'").replace("%", " percent")
    text = re.sub(r"(?<=\d),(?=\d{3})", "", text)
    text = re.sub(r"[^a-z0-9' ]+", " ", text)
    return " ".join(spelled_numbers_as_digits(text.split()))


def main() -> None:
    refs = json.load(open(sys.argv[1]))
    runs = {label: json.load(open(path))["texts"] for label, path in (("off", sys.argv[2]), ("on", sys.argv[3]))}
    groups = defaultdict(lambda: {"off": ([], []), "on": ([], [])})
    better = worse = same = 0
    for clip_id, ref in sorted(refs.items()):
        # A take with no transcript (a silent take keeps no audio) counts as
        # an empty transcript, so a condition's failures stay in its WER.
        for label, texts in runs.items():
            if clip_id not in texts:
                print(f"missing {label} {clip_id}: scored as empty")
        noise = clip_id.split("-", 1)[1]
        wers = {}
        for label, texts in runs.items():
            hyp = norm(texts.get(clip_id, ""))
            for key in (noise, "all"):
                groups[key][label][0].append(norm(ref))
                groups[key][label][1].append(hyp)
            wers[label] = jiwer.wer(norm(ref), hyp)
        if wers["on"] < wers["off"]:
            better += 1
        elif wers["on"] > wers["off"]:
            worse += 1
        else:
            same += 1
    print(f"{'set':<16}{'WER off':>9}{'WER on':>9}")
    for key in sorted(groups, key=lambda k: (k == "all", k)):
        row = {label: jiwer.wer(*groups[key][label]) for label in ("off", "on")}
        print(f"{key:<16}{row['off']:>9.1%}{row['on']:>9.1%}")
    print(f"per clip, on vs off: {better} better, {worse} worse, {same} same")

    if len(sys.argv) > 4:
        takes = [json.loads(line) for line in open(sys.argv[4]) if line.strip()]
        for vp in (False, True):
            rows = [t for t in takes if t["vp"] == vp]
            if not rows:
                continue
            def med(key):
                values = [t[key] for t in rows if t.get(key) is not None]
                return f"{statistics.median(values):.0f}" if values else "-"
            failed = sum(1 for t in rows if t.get("failed") or not t.get("frames"))
            print(f"vp={'on ' if vp else 'off'} takes={len(rows)} capture start median={med('capture_start_ms')} ms "
                  f"first buffer median={med('first_buffer_ms')} ms failed={failed}")


if __name__ == "__main__":
    main()
