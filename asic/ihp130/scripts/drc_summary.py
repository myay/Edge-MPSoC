#!/usr/bin/env python3
# =============================================================================
# DRC summary: violations per rule, from the KLayout result database
#
# Called by run.sh (./run.sh drc). Standalone:
#   python3 drc_summary.py build/drc/<top>_<top>_full.lyrdb build/drc/summary.rpt
#
# The PDK DRC (run_drc.py) writes all markers into one result database
# (.lyrdb, XML): one <category> per rule (name and description), one <item>
# per violation (its rule and the cell it was found in). This script counts
# the items per rule and writes a short table; the markers themselves are
# looked at in KLayout (Tools -> Marker Browser, or scripts/open_gds.sh).
# Only the Python standard library is used.
# =============================================================================

import os
import sys
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict

if len(sys.argv) != 3:
    print("Usage: drc_summary.py <result.lyrdb> <summary.rpt>")
    sys.exit(1)
lyrdb, out = sys.argv[1], sys.argv[2]

root = ET.parse(lyrdb).getroot()

# Rule descriptions, e.g. "M2.b" -> "5.17. M2.b: Min. Metal2 ... space ..."
descriptions = {}
for cat in root.iter("category"):
    name = cat.findtext("name")
    if name:
        descriptions[name] = (cat.findtext("description") or "").strip()

# Violations per rule, and in which cells they were found
count = Counter()
cells = defaultdict(Counter)
for item in root.iter("item"):
    rule = (item.findtext("category") or "?").strip("'")
    count[rule] += 1
    cells[rule][(item.findtext("cell") or "?").strip("'")] += 1

lines = []
total = sum(count.values())
lines.append(f"DRC result: {os.path.basename(lyrdb)}")
lines.append(f"Rules checked: {len(descriptions)}, violated: {len(count)}, "
             f"violations: {total}")
lines.append("")
if total:
    lines.append(f"{'Rule':<10} {'Count':>7}  {'Cells (count)':<30}  Description")
    lines.append("-" * 110)
    for rule, n in sorted(count.items(), key=lambda kv: -kv[1]):
        where = ", ".join(f"{c} ({k})" for c, k in cells[rule].most_common(2))
        desc = descriptions.get(rule, "")
        # drop the section number at the start ("5.17. M2.b: ...")
        desc = desc.split(": ", 1)[-1] if ": " in desc else desc
        lines.append(f"{rule:<10} {n:>7}  {where:<30}  {desc}")
else:
    lines.append("No violations: DRC clean.")

text = "\n".join(lines) + "\n"
with open(out, "w") as f:
    f.write(text)
print(text, end="")
