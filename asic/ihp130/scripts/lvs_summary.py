#!/usr/bin/env python3
# =============================================================================
# LVS summary: which circuits match, and what differs where they do not
#
# Called by run.sh (./run.sh lvs) with the Python environment of KLayout
# (it needs the klayout package). Standalone:
#   /opt/klayout-venv/bin/python lvs_summary.py build/lvs/<top>.lvsdb \
#       build/lvs/<top>.log build/lvs/summary.rpt
#
# The LVS result database (.lvsdb) holds both netlists (extracted from the
# layout, and the reference) and their cross reference: for every circuit
# (the chip and every cell type) whether it matches, and for every net,
# device, pin and subcircuit instance inside whether it found its partner.
# Status per circuit, as KLayout reports it:
#   Match     both sides equal
#   NoMatch / Mismatch  no partner found or differences inside; the column
#             "Where" says whether the circuit exists on both sides (then
#             the differing nets, devices, pins are counted) or on one only
#   Skipped   not compared, because a cell inside it does not match
# The whole design is LVS clean when the top cell matches. Look at the
# details in KLayout: File -> Open the .lvsdb (netlist browser).
# =============================================================================

import collections
import sys

import klayout.db as db

if len(sys.argv) != 4:
    print("Usage: lvs_summary.py <result.lvsdb> <lvs log> <summary.rpt>")
    sys.exit(1)
lvsdb, log, out = sys.argv[1:4]

with open(log, errors="replace") as f:
    log_text = f.read()
if "Congratulations! Netlists match" in log_text:
    result = "MATCH (layout and reference netlist are equal)"
elif "Netlists don't match" in log_text:
    result = "NO MATCH (see the circuits below)"
else:
    result = "UNKNOWN (LVS did not finish, see the log)"

lvs = db.LayoutVsSchematic()
lvs.read(lvsdb)
xref = lvs.xref()
NCR = db.NetlistCrossReference


def status(obj):
    return str(obj.status()).split(".")[-1]


lines = [f"LVS: {result}", ""]
per_status = collections.Counter()
problems = []
top_name = None
for cp in xref.each_circuit_pair():
    circuit = cp.first() or cp.second()
    name = circuit.name
    s = status(cp)
    per_status[s] += 1
    if s == "Match":
        continue
    detail = collections.Counter()
    for kind, pairs in (("nets", xref.each_net_pair(cp)),
                        ("devices", xref.each_device_pair(cp)),
                        ("pins", xref.each_pin_pair(cp)),
                        ("subcircuits", xref.each_subcircuit_pair(cp))):
        for p in pairs:
            if status(p) not in ("Match", "MatchWithWarning"):
                detail[kind] += 1
    side = "both" if cp.first() and cp.second() else ("layout only" if cp.first() else "reference only")
    problems.append((name, s, side, dict(detail)))

lines.append("Circuits: " + ", ".join(f"{k} {v}" for k, v in sorted(per_status.items())))
lines.append("")
if problems:
    lines.append(f"{'Circuit':<40} {'Status':<10} {'Where':<15} Differences")
    lines.append("-" * 100)
    for name, s, side, d in sorted(problems, key=lambda p: (p[1], p[0])):
        diff = ", ".join(f"{v} {k}" for k, v in d.items()) or "-"
        lines.append(f"{name:<40} {s:<10} {side:<15} {diff}")
else:
    lines.append("All circuits match.")

text = "\n".join(lines) + "\n"
with open(out, "w") as f:
    f.write(text)
print(text, end="")
