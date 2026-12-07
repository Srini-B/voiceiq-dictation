#!/usr/bin/env python3
"""Summarises one sample.py log by phase and checks it against the budget.

    budget.py mem.log     exit 0 within budget, 1 over it, 2 the run is not usable

A phase runs from its MARK line to the next. steady = median of its last
1.5 s; max = its highest sample; the kernel's phys_footprint_peak is read
at the end of the run. The budget (MB, docs/IOS.md "Memory"), set from
main at 0.11.0 (e2e7efd4, 2026-12-07, four sessions in the field zoo:
steady 38.7 to 42.6 with the emoji panel, peak 48.4 to 50.8, growth -0.2
to 0.6) with about 4 MB of room, under iOS's limit near 60 MB:
  STEADY  steady of every phase but the memory warning's
  PEAK    the kernel's peak over the whole run
  GROWTH  steady after the 12th reopen minus after the 2nd: memory kept per
          dismissal, which iOS's limit turns into a fallback to its own keyboard"""
import os
import statistics
import sys

BUDGET = {name: float(os.environ.get(f"KBM_{name}", default))
          for name, default in (("STEADY", 46), ("PEAK", 56), ("GROWTH", 3))}
# Phases a usable run has. The steady budget covers every phase but
# `memwarn`, the warning's own few seconds: reopenN ends with the keyboard
# up, dismissN with it down, and both are memory the process holds.
NEEDED = ("appear", "typing", "slides", "dismiss1", "reopen2", "reopen12", "emoji", "after_warn", "end")


def main():
    marks, samples = [], []
    for line in open(sys.argv[1]):
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "MARK":
            marks.append((float(parts[0]), parts[2]))
        elif len(parts) == 4:
            samples.append((float(parts[0]), parts[1], float(parts[2]), float(parts[3])))
    phases, pids = {}, set()
    print(f"{'phase':<12}{'steady':>8}{'max':>8}{'n':>6}")
    for index, (start, name) in enumerate(marks):
        end = marks[index + 1][0] if index + 1 < len(marks) else float("inf")
        inside = [s for s in samples if start <= s[0] < end]
        if not inside:
            print(f"{name:<12}{'-':>8}")
            continue
        last = inside[-1][0]
        steady = statistics.median(s[2] for s in inside if s[0] >= last - 1.5)
        phases[name] = steady
        pids.update(s[1] for s in inside)
        print(f"{name:<12}{steady:>8.1f}{max(s[2] for s in inside):>8.1f}{len(inside):>6}")
    measured = [s for s in samples if marks and s[0] >= marks[0][0]]
    missing = [name for name in NEEDED if name not in phases]
    if missing or len(pids) != 1:
        # A second process means the keyboard was ended and started again
        # mid-run, which hides what the first one held.
        print(f"UNUSABLE: phases without samples {missing}, keyboard processes {sorted(pids)}")
        return 2
    peak = measured[-1][3]
    growth = phases["reopen12"] - phases["reopen2"]
    worst = max((name for name in phases if name != "memwarn"), key=lambda name: phases[name])
    checks = [(f"steady ({worst})", phases[worst], BUDGET["STEADY"]),
              ("kernel peak", peak, BUDGET["PEAK"]),
              ("growth over 10 reopens", growth, BUDGET["GROWTH"])]
    over = False
    for what, value, limit in checks:
        ok = value <= limit
        over |= not ok
        print(f"{'ok  ' if ok else 'OVER'} {what}: {value:.1f} MB (budget {limit:g})")
    return 1 if over else 0


if __name__ == "__main__":
    sys.exit(main())
