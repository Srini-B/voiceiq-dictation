#!/usr/bin/env python3
"""Voices that learn across meetings (KnownVoices in SpeakerVoices.swift),
replayed over DiarizeProbe clusters of AMI meetings, to check that naming
improves without the user and that no voice drifts or merges two people.

Usage: learning.py DIR [CONDITION ...]
DIR holds references/ (prepare.py's ami-<meeting>-reference.json and
ami-speakers.json) and one folder per audio condition (clean/, opus16/,
phone/), each with DiarizeProbe's ami-<meeting>-<far|room>.json. With no
CONDITION, every folder under DIR but references/ is used.

Each sequence is 21 meetings in order: ES2004a, IS1009a, ES2004b, TS3003a,
ES2004c, ES2004d, then ES2004b-d five more times in other audio. The first meeting of each group of people (ES2004a,
IS1009a, TS3003a) names its speakers by clue, as the call window or the
calendar would; nobody types a name anywhere. Every later ES2004 meeting is
named by voice alone, and its speakers then teach the voices as the app
does. Each sequence rotates through every condition and track (far or room),
starting at a different one.

Prints, per sequence: names right, wrong and left out in the ES2004 meetings after the first; every
update and whether it moved the right person; each person's average at the
end against their own clean voice and against the nearest other person.
NO_LEARNING=1 keeps every voice as its first meeting left it, for comparison.
A wrong name, an update to the wrong person, or two people's averages
within 0.3 of each other fails the run (exit 1)."""
import itertools, json, math, os, sys
from collections import defaultdict

SAME, MARGIN, MIN_SECONDS = 0.3, 0.1, 5.0
STRONG, STRONG_GAP, SOLID, SOLID_GAP = 0.2, 0.3, 0.3, 0.2
# Then ES2004b-d five times more, each time in other audio, for drift over 21 meetings.
ORDER = ["ES2004a", "IS1009a", "ES2004b", "TS3003a", "ES2004c", "ES2004d"] + ["ES2004b", "ES2004c", "ES2004d"] * 5
DAY_ONE = {"ES2004a", "IS1009a", "TS3003a"}
ROLE = {"Project Manager": "PM", "Marketing Expert": "ME", "Industrial Designer": "ID", "User Interface Designer": "UI"}

D = sys.argv[1]
conditions = sys.argv[2:] or sorted(c for c in os.listdir(D) if os.path.isdir(f"{D}/{c}") and c != "references")
speakers = json.load(open(f"{D}/references/ami-speakers.json"))


def unit(v):
    n = math.sqrt(sum(x * x for x in v))
    return [x / n for x in v] if n > 0 else None


def dist(a, b):
    return 1 - sum(x * y for x, y in zip(a, b))


def person(meeting, label):
    if label.startswith("Speaker "):
        return speakers[meeting][label[-1]]["global_name"]
    for v in speakers[meeting].values():
        if v["role"] == ROLE[label]:
            return v["global_name"]


def voices(condition, meeting, track):
    """Each cluster as a transcript speaker: its voice, talk and true person."""
    probe = json.load(open(f"{D}/{condition}/ami-{meeting}-{track}.json"))
    ref = json.load(open(f"{D}/references/ami-{meeting}-reference.json"))["segments"]
    overlap = defaultdict(lambda: defaultdict(float))
    for s in probe["segments"]:
        for r in ref:
            x = min(s["end"], r["end"]) - max(s["start"], r["start"])
            if x > 0:
                overlap[s["speaker"]][r["speaker"]] += x
    sums = {}
    for c in probe["chunks"]:
        e = unit(c["embedding"])
        if e is None:
            continue
        s = sums.setdefault(c["speaker"], [0.0] * len(e))
        for i, x in enumerate(e):
            s[i] += x
    out = {}
    for cid, o in overlap.items():
        if cid not in sums:
            continue
        top = max(o, key=o.get)
        out[cid] = dict(v=unit(sums[cid]), sec=sum(o.values()), who=person(meeting, top))
    return out


class Known:
    def __init__(self):
        self.people = {}  # name -> {"avg": [...], "prints": [...]}

    def distance(self, name, v):
        p = self.people[name]
        return min(dist(x, v) for x in [p["avg"]] + p["prints"])

    def ranked(self, v):
        return sorted(((n, self.distance(n, v)) for n in self.people), key=lambda t: t[1])

    def weight(self, best, runner):
        if os.environ.get("NO_LEARNING"):
            return None
        if best <= STRONG and runner - best >= STRONG_GAP:
            return 0.15
        if best <= SOLID and runner - best >= SOLID_GAP:
            return 0.05
        return None

    def learn(self, heard, clues, by_voice, log):
        """KnownVoices for a meeting nobody typed in: clues start people,
        rock-solid matches (judged against the voices before this meeting)
        move them, one speaker per person, closest first."""
        before = {n: {"avg": p["avg"], "prints": p["prints"]} for n, p in self.people.items()}
        snapshot = Known()
        snapshot.people = before
        claimed, candidates = set(), []
        for cid, h in sorted(heard.items()):
            if h["sec"] < MIN_SECONDS:
                continue
            near = snapshot.ranked(h["v"])
            clue = clues.get(cid)
            if clue and clue not in self.people and (not near or near[0][1] > SAME):
                self.people[clue] = {"avg": h["v"], "prints": []}
                claimed.add(clue)
                log.append(("new", clue, h["who"]))
                continue
            if not near:
                continue
            best, d = near[0]
            w = self.weight(d, near[1][1] if len(near) > 1 else 2)
            other = clue or by_voice.get(cid)
            if w is None or (other and other != best):
                continue
            candidates.append((d, best, w, h))
        for d, best, w, h in sorted(candidates, key=lambda t: t[0]):
            if best in claimed:
                continue
            claimed.add(best)
            avg = self.people[best]["avg"]
            self.people[best]["avg"] = unit([a * (1 - w) + b * w for a, b in zip(avg, h["v"])])
            log.append((f"{int(w * 100)}%", best, h["who"]))

    def name(self, heard):
        """SpeakerVoices.named with nothing on screen and nothing typed."""
        pairs = []
        for cid, h in heard.items():
            if h["sec"] < MIN_SECONDS or not self.people:
                continue
            near = self.ranked(h["v"])
            if near[0][1] <= SAME and (len(near) < 2 or near[1][1] - near[0][1] >= MARGIN):
                pairs.append((near[0][1], cid, near[0][0]))
        out, given = {}, set()
        for _, cid, n in sorted(pairs):
            if n not in given:
                out[cid] = n
                given.add(n)
        return out


# Each person's own voice: the mean of their clean clusters, both tracks.
truth = defaultdict(list)
for m in dict.fromkeys(ORDER):
    for t in ("far", "room"):
        if os.path.exists(f"{D}/clean/ami-{m}-{t}.json"):
            for h in voices("clean", m, t).values():
                truth[h["who"]].append(h["v"])
truth = {p: unit([sum(x) for x in zip(*vs)]) for p, vs in truth.items()}

failed = False
totals = defaultdict(int)
tracks = ["far", "room"]
if not conditions:
    sys.exit("no audio conditions under DIR")
combos = list(itertools.product(conditions, tracks))
# Each sequence rotates through the conditions and tracks from a different start.
for shift in range(len(combos)):
    plan = [combos[(shift + i) % len(combos)] for i in range(len(ORDER))]
    known, log, named = Known(), [], defaultdict(int)
    for meeting, (cond, track) in zip(ORDER, plan):
        heard = voices(cond, meeting, track)
        if meeting in DAY_ONE:
            clues = {cid: h["who"] for cid, h in heard.items()}
            known.learn(heard, clues, {}, log)
            continue
        by_voice = known.name(heard)
        for cid, h in heard.items():
            if h["sec"] < MIN_SECONDS:
                continue
            n = by_voice.get(cid)
            named["unnamed" if n is None else "right" if n == h["who"] else "wrong"] += 1
        known.learn(heard, {}, by_voice, log)
    moves = [e for e in log if e[0] != "new"]
    bad = [e for e in log if e[1] != e[2]]
    es = [p for p in known.people if p in truth and any(p == person("ES2004a", f"Speaker {k}") for k in "ABCD")]
    drift = max(dist(known.people[p]["avg"], truth[p]) for p in es) if es else 0
    apart = min((dist(known.people[a]["avg"], known.people[b]["avg"]) for a, b in itertools.combinations(known.people, 2)), default=2)
    plan_text = " ".join(f"{c}/{t}" for c, t in plan)
    print(f"{plan_text}: right {named['right']} wrong {named['wrong']} unnamed {named['unnamed']}; "
          f"updates {len(moves)} wrong-person {len(bad)}; worst drift {drift:.3f}; closest two people {apart:.3f}")
    for k in ("right", "wrong", "unnamed"):
        totals[k] += named[k]
    totals["updates"] += len(moves)
    totals["bad"] += len(bad)
    totals["runs"] += 1
    totals["drift"] = max(totals["drift"], drift)
    totals["apart"] = min(totals.get("apart", 2), apart)
    if named["wrong"] or bad or apart < SAME:
        failed = True
    if not sum(named.values()):
        print("  no speakers to name: insufficient data")
        failed = True
print(f"TOTAL {totals['runs']} sequences: right {totals['right']} wrong {totals['wrong']} unnamed {totals['unnamed']}; "
      f"updates {totals['updates']} wrong-person {totals['bad']}; worst drift {totals['drift']:.3f}; "
      f"closest two people {totals['apart']:.3f}")
sys.exit(1 if failed else 0)
