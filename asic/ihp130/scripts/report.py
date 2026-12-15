#!/usr/bin/env python3
# =============================================================================
# Final report: the results of a whole run in one folder (build/report/)
#
# Called by run.sh (./run.sh report, last stage), which then packs the folder
# into build/report_<top>_<date>_<commit>.tar.gz (one file to copy).
# Standalone:
#   python3 report.py <build dir> <top> <flow dir>
#
# Collects what the stages left in build/ (nothing is computed again):
#   summary.md      one page: chip size, timing per corner, power, IR drop,
#                   DRC, LEC, LVS, runtimes, tool / PDK / flow versions
#   images/         layout picture of every stage, picture of the final GDS
#   files/          <top>.gds (final layout), <top>_drc.lyrdb (DRC markers,
#                   KLayout Marker Browser), 8_drt.odb (for openroad -gui),
#                   9_final.v (final netlist)
#   synth/ sta/ pnr/ gds/ drc/ lec/ lvs/   the reports and logs of the stages
#                   (not the LVS database, about 0.5 GB: it stays in build/lvs/)
# Missing results (stage not run) are marked as "not run".
# Versions are passed by run.sh in environment variables (VERSION_*).
# Only the Python standard library is used.
# =============================================================================

import os
import re
import shutil
import sys
from datetime import datetime

if len(sys.argv) != 4:
    print("Usage: report.py <build dir> <top> <flow dir>")
    sys.exit(1)
build, top, flow = sys.argv[1:4]
rep = os.path.join(build, "report")
pnr = os.path.join(build, "pnr")


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return None


def copy(src, dst_dir, name=None):
    """Copy a file or folder into the report (skipped if missing)."""
    if not os.path.exists(src):
        return False
    os.makedirs(dst_dir, exist_ok=True)
    dst = os.path.join(dst_dir, name or os.path.basename(src))
    if os.path.isdir(src):
        shutil.copytree(src, dst, dirs_exist_ok=True)
    else:
        shutil.copy2(src, dst)
    return True


def find(pattern, text, default="?"):
    m = re.search(pattern, text or "")
    return m.group(1) if m else default


# Fresh folder for every report
shutil.rmtree(rep, ignore_errors=True)
os.makedirs(rep)

# -----------------------------------------------------------------------------
# Files and folders
# -----------------------------------------------------------------------------

files = os.path.join(rep, "files")
copy(os.path.join(build, "gds", f"{top}.gds"), files)
copy(os.path.join(build, "drc", f"{top}_{top}_full.lyrdb"), files, f"{top}_drc.lyrdb")
copy(os.path.join(pnr, "8_drt.odb"), files)
copy(os.path.join(pnr, "9_final.v"), files)

for sub in ("synth", "sta"):
    src = os.path.join(build, sub)
    if os.path.isdir(src):
        for entry in os.listdir(src):
            path = os.path.join(src, entry)
            # reports and logs only, not the netlists (in files/ or rebuilt by synth)
            if os.path.isdir(path) or entry.endswith((".log", ".rpt", ".txt")):
                copy(path, os.path.join(rep, sub))
copy(os.path.join(pnr, "reports"), os.path.join(rep, "pnr"))
for entry in sorted(os.listdir(pnr)) if os.path.isdir(pnr) else []:
    if entry.endswith(".log"):
        copy(os.path.join(pnr, entry), os.path.join(rep, "pnr"))
for entry in ("def.log", "merge.log", "seal.log", "fill.log", "libraries.txt"):
    copy(os.path.join(build, "gds", entry), os.path.join(rep, "gds"))
for entry in ("summary.rpt", "drc.log"):
    copy(os.path.join(build, "drc", entry), os.path.join(rep, "drc"))
for entry in ("summary.rpt", "eqy.log", "lec.eqy", "failed"):
    copy(os.path.join(build, "lec", entry), os.path.join(rep, "lec"))
# not the .lvsdb (about 0.5 GB): it stays in build/lvs/ on the machine of the run
for entry in ("summary.rpt", f"{top}.log", "cdl.log"):
    copy(os.path.join(build, "lvs", entry), os.path.join(rep, "lvs"))

images = os.path.join(rep, "images")
stages = sorted(d for d in os.listdir(os.path.join(pnr, "reports"))
                if os.path.isfile(os.path.join(pnr, "reports", d, "layout.png"))) \
    if os.path.isdir(os.path.join(pnr, "reports")) else []
for stage in stages:
    copy(os.path.join(pnr, "reports", stage, "layout.png"), images, f"{stage}.png")
copy(os.path.join(build, "gds", f"{top}.png"), images, "10_gds.png")

# -----------------------------------------------------------------------------
# summary.md
# -----------------------------------------------------------------------------

md = []
md.append(f"# Run report: {top}")
md.append("")
md.append(f"Created {datetime.now():%Y-%m-%d %H:%M}, build folder `{build}`.")
md.append("")

md.append("## Versions")
md.append("")
md.append("| | |")
md.append("|---|---|")
for key, label in (("FLOW", "Flow (git commit)"), ("PDK", "IHP PDK (commit)"),
                   ("ORFS", "ORFS IHP data"), ("YOSYS", "Yosys"),
                   ("OPENROAD", "OpenROAD"), ("KLAYOUT", "KLayout")):
    md.append(f"| {label} | {os.environ.get('VERSION_' + key, '?')} |")
md.append("")

md.append("## Chip")
md.append("")
area = read(os.path.join(pnr, "reports", "8_drt", "area.rpt"))
if area:
    md.append("```")
    md.append(area.rstrip())
    md.append("```")
else:
    md.append("Not run (stage drt).")
md.append("")

md.append("## Timing and power (after extraction, stage final)")
md.append("")
rows = []
for corner in ("typ", "fast", "slow"):
    s = read(os.path.join(pnr, "reports", "9_final", corner, "summary.rpt"))
    p = read(os.path.join(pnr, "reports", "9_final", corner, "power.rpt"))
    if not s:
        continue
    power = find(r"(?m)^Total\s+\S+\s+\S+\s+\S+\s+(\S+)", p or "", None)
    power = f"{float(power) * 1000:.1f} mW" if power else "?"
    setup = find(r"worst slack setup:\s+(\S+)", s)
    endpoints = find(r"violating endpoints setup:\s+(\S+)", s)
    hold = find(r"worst slack hold:\s+(\S+)", s)
    fmax = find(r"sys_clk period_min = \S+ fmax = (\S+)", s)
    slew = find(r"max slew violations:\s+(\S+)", s)
    rows.append(f"| {corner} | {setup} ns | {endpoints} | {hold} ns "
                f"| {fmax} MHz | {slew} | {power} |")
if rows:
    md.append("| Corner | Setup WNS | Setup endpoints | Hold WNS | f_max sys_clk | Slew violations | Power |")
    md.append("|---|---|---|---|---|---|---|")
    md.extend(rows)
else:
    md.append("Not run (stage final).")
md.append("")

log = read(os.path.join(pnr, "final_typ.log"))
if log and "IR report" in log:
    md.append("IR drop (typ): " + ", ".join(
        f"{net} worst {float(v) * 1000:.1f} mV ({pct} %)"
        for net, v, pct in re.findall(
            r"Net\s+:\s+(\S+).*?Worstcase IR drop:\s+(\S+) V.*?Percentage drop\s+:\s+(\S+) %",
            log, re.S)))
    md.append("")

md.append("## DRC (PDK minimum rule set)")
md.append("")
drc = read(os.path.join(build, "drc", "summary.rpt"))
if drc:
    md.append("```")
    md.append(drc.rstrip())
    md.append("```")
    md.append("")
    md.append(f"Markers: `files/{top}_drc.lyrdb` (see below).")
else:
    md.append("Not run (stage drc).")
md.append("")

md.append("## LEC (synthesis netlist vs. final netlist)")
md.append("")
lec = read(os.path.join(build, "lec", "summary.rpt"))
if lec:
    md.append("```")
    md.append(lec.rstrip())
    md.append("```")
else:
    md.append("Not run (stage lec).")
md.append("")

md.append("## LVS (layout vs. final netlist; pads and SRAMs as black boxes)")
md.append("")
lvs = read(os.path.join(build, "lvs", "summary.rpt"))
if lvs:
    md.append("```")
    md.append(lvs.rstrip())
    md.append("```")
else:
    md.append("Not run (stage lvs).")
md.append("")

md.append("## Runtimes")
md.append("")
times = read(os.path.join(build, "runtimes.txt"))
if times:
    md.append("| Stage | Runtime |")
    md.append("|---|---|")
    for line in times.split("\n"):
        if line.strip():
            stage, sec = line.split()
            sec = int(sec)
            md.append(f"| {stage} | {sec // 60} min {sec % 60:02d} s |")
else:
    md.append("No runtimes recorded.")
md.append("")

md.append("## Images")
md.append("")
# in stage order (1_floorplan ... 10_gds)
for img in sorted(os.listdir(images) if os.path.isdir(images) else [],
                  key=lambda n: int(n.split("_")[0])):
    md.append(f"- `images/{img}`")
md.append("")

md.append("## How to look at the files")
md.append("")
md.append("Unpack the archive into asic/ihp130/build/ (see the README), then from asic/ihp130:")
md.append("")
md.append("```bash")
md.append(f"scripts/open_gds.sh build/report/files/{top}.gds   # layout + DRC markers (KLayout)")
md.append("openroad -gui                                    # then: read_db build/report/files/8_drt.odb")
md.append("```")
md.append("")

with open(os.path.join(rep, "summary.md"), "w") as f:
    f.write("\n".join(md))
print(f"Written: {os.path.join(rep, 'summary.md')}")
