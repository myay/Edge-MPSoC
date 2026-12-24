#!/usr/bin/env python3
"""Print the code coverage (blocks, branches, toggles) of the own RTL.

The model is built with --coverage-line --coverage-toggle and
verification/uvm/code_coverage.vlt (run_soc_tb.sh 'cov'), which instruments
only the own RTL of the SoC. Verilator writes the hit count of every coverage
point to coverage.dat, next to the covergroup bins (cov_report.py). This
script adds up the counts of several runs and prints per file:

  blocks    statement blocks (v_line): was the code executed?
  branches  if/else and case branches (v_branch): was each direction taken?
  toggles   every bit of every signal 0->1 and 1->0 (v_toggle)

With -u it also lists what was not covered: block and branch lines, and per
signal the number of toggle points that were never hit. Annotated sources:
  verilator_coverage --annotate <dir> --annotate-min 1 <coverage.dat ...>

Usage:
    python3 verification/uvm/scripts/code_cov_report.py [-u] [coverage.dat ...]
    (default: obj_dir_uvm/coverage.dat)
"""
import re
import sys
from collections import OrderedDict, defaultdict

KINDS = OrderedDict([("v_line", "blocks"), ("v_branch", "branches"), ("v_toggle", "toggles")])


def parse(path):
    """Yield (key, fields, count) for every code coverage point in coverage.dat."""
    with open(path) as f:
        for line in f:
            if not line.startswith("C '"):
                continue
            key, count = line[3:].rsplit("' ", 1)
            fields = dict(x.split("\x02", 1) for x in key.split("\x01") if "\x02" in x)
            if fields.get("page", "").split("/")[0] in KINDS:
                yield key, fields, int(count)


def main():
    args = sys.argv[1:]
    uncovered = "-u" in args
    paths = [a for a in args if a != "-u"] or ["obj_dir_uvm/coverage.dat"]

    points = {}          # key -> [fields, count], counts added over all runs
    for path in paths:
        for key, fields, count in parse(path):
            if key in points:
                points[key][1] += count
            else:
                points[key] = [fields, count]
    if not points:
        print(f"no code coverage points in {' '.join(paths)} (built with 'cov'?)")
        return 1

    # per file and kind: [hit, total]
    stats = defaultdict(lambda: {k: [0, 0] for k in KINDS})
    missed = defaultdict(list)                    # file -> uncovered blocks/branches
    untoggled = defaultdict(lambda: defaultdict(lambda: [0, 0]))   # file -> signal -> [missed, total]
    for fields, count in points.values():
        f, kind = fields["f"], fields["page"].split("/")[0]
        s = stats[f][kind]
        s[1] += 1
        s[0] += count > 0
        if kind == "v_toggle":
            sig = re.sub(r"(\[\d+\])?:\S+$", "", fields.get("o", ""))
            t = untoggled[f][sig]
            t[1] += 1
            t[0] += count == 0
        elif count == 0:
            missed[f].append((int(fields.get("l", 0)), fields.get("o", ""), fields.get("h", "")))

    def pct(hit, n):
        return f"{100.0 * hit / n:5.1f} % ({hit}/{n})" if n else "-"

    if len(paths) > 1:
        print(f"merged code coverage of {len(paths)} runs")
        print(f"{'file':<74}" + "".join(f"{name:>22}" for name in KINDS.values()))
        total = {k: [0, 0] for k in KINDS}
    for f in sorted(stats):
        for k in KINDS:
            total[k][0] += stats[f][k][0]
            total[k][1] += stats[f][k][1]
            print(f"{f:<74}" + "".join(f"{pct(*stats[f][k]):>22}" for k in KINDS))
            print(f"{'total':<74}" + "".join(f"{pct(*total[k]):>22}" for k in KINDS))

    if uncovered:
        for f in sorted(stats):
            if not missed[f] and not any(m for m, _ in untoggled[f].values()):
                continue
            print(f"\n{f}")
            for line, what, hier in sorted(set(missed[f])):
                print(f"    line {line:<5} {what:<8} not covered   ({hier})")
            for sig, (m, n) in sorted(untoggled[f].items()):
                if m:
                    print(f"    toggle {sig:<40} {m} of {n} points never hit")
    return 0


if __name__ == "__main__":
    sys.exit(main())
