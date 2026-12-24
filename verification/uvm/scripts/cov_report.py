#!/usr/bin/env python3
"""Print the functional coverage (covergroup bins) of one or more Verilator runs.

Verilator writes the hit count of every covergroup bin to coverage.dat when
the model is built with --coverage-user. This script groups the bins by
covergroup and coverpoint and marks the bins that were never hit. With
several files (e.g. one per regression run), the hit counts are added up:
the result is the coverage of all runs together.

Usage:
    python3 verification/uvm/scripts/cov_report.py [coverage.dat ...]
    (default: obj_dir_uvm/coverage.dat)
"""
import sys
from collections import OrderedDict


def parse(path):
    """Yield (hierarchy, count) for every covergroup bin in coverage.dat."""
    with open(path) as f:
        for line in f:
            if not line.startswith("C '"):
                continue
            key, count = line[3:].rsplit("' ", 1)
            # fields are separated by \x01, name and value by \x02
            fields = dict(x.split("\x02", 1) for x in key.split("\x01") if "\x02" in x)
            if fields.get("t") == "covergroup":
                yield fields["h"], int(count)


def main():
    paths = sys.argv[1:] or ["obj_dir_uvm/coverage.dat"]
    points = OrderedDict()               # "group.coverpoint" -> {bin: count}
    for path in paths:
        for hier, count in parse(path):
            group_point, _, bin_name = hier.rpartition(".")
            bins = points.setdefault(group_point, OrderedDict())
            bins[bin_name] = bins.get(bin_name, 0) + count

    if not points:
        print(f"no covergroup bins in {' '.join(paths)} (built with --coverage-user?)")
        return 1

    if len(paths) > 1:
        print(f"merged coverage of {len(paths)} runs")
    total = hit = 0
    for group_point, bins in points.items():
        n_hit = sum(1 for c in bins.values() if c > 0)
        total += len(bins)
        hit += n_hit
        name = group_point.split(".")[-1]
        print(f"{name:<16} {100.0 * n_hit / len(bins):5.1f} %  ({n_hit}/{len(bins)} bins)")
        for bin_name, count in bins.items():
            mark = "" if count > 0 else "   <-- not hit"
            print(f"    {bin_name:<20} {count:6d}{mark}")
    # after both loops: one total line
    print(f"{'total':<16} {100.0 * hit / total:5.1f} %  ({hit}/{total} bins)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
