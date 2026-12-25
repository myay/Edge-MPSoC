#!/usr/bin/env bash
# =============================================================================
# Edge-MPSoC ASIC flow (IHP SG13G2, 130 nm) - main RTL-to-GDS runner
#
# Usage: ./run.sh [stage ...]
#   no argument  -> run all stages in order
#   synth        -> Yosys synthesis (scripts/yosys_synth.tcl)
#   sta          -> static timing analysis with OpenSTA (scripts/sta.tcl)
#   floorplan    -> OpenROAD: die/core size, rows, tracks, I/O pad ring
#                   (scripts/or_padring.tcl), SRAM macro placement
#                   (scripts/or_floorplan.tcl)
#   pdn          -> OpenROAD: power grid (ring, stripes, rails, SRAM connection)
#                   (scripts/or_pdn.tcl)
#   pins         -> OpenROAD: rough placement without pins, then I/O pins on
#                   the die edge close to their logic (scripts/or_pins.tcl);
#                   with pads nothing to do (ports sit on their pads)
#   place        -> OpenROAD: global + detailed placement, timing with
#                   estimated wires, IR drop (scripts/or_place.tcl)
#   repair       -> OpenROAD: fix max slew / capacitance / fanout with buffers
#                   and resizing (scripts/or_repair.tcl)
#   cts          -> OpenROAD: clock tree synthesis, then repair_timing (setup
#                   and hold with the real clock) (scripts/or_cts.tcl)
#   grt          -> OpenROAD: global routing, repair with the routed wires,
#                   antenna repair (scripts/or_grt.tcl)
#   drt          -> OpenROAD: detailed routing, antenna check/repair, filler
#                   cells (scripts/or_drt.tcl; THREADS, default all cores)
#   final        -> OpenROAD: extraction (OpenRCX), final timing, design rules
#                   and power at the typ, fast and slow corner, IR drop
#                   (scripts/or_final.tcl)
#   gds          -> layout for the fab (build/gds/<top>.gds): DEF export
#                   (scripts/or_gds.tcl), merge with the cell layouts in
#                   KLayout (scripts/kl_gds.py), seal ring (with pads, PDK
#                   script sealring.py) and metal / active fill (PDK fill
#                   scripts, scripts/kl_fill.py)
#   drc          -> design rule check of the GDS with the PDK rule deck
#                   (KLayout, run_drc.py, minimum rule set of the foundry
#                   precheck); summary per rule (scripts/drc_summary.py)
#   lec          -> logic equivalence check of the synthesis netlist and the
#                   final netlist (Yosys EQY): did place & route keep the
#                   function? (needs final, about 30 min on a server)
#   lvs          -> layout versus schematic: the circuit extracted from the
#                   GDS against the final netlist (KLayout, PDK rule deck,
#                   pads and SRAMs as black boxes; scripts/or_lvs.tcl,
#                   lvs_deck.py, lvs_summary.py; needs gds, about 2.5 h)
#   report       -> all results of the run in build/report/ (summary.md,
#                   images, GDS, DRC markers, reports, logs) and packed into
#                   one file build/report_<top>_<date>_<commit>.tar.gz
#                   (scripts/report.py)
#
# Checks (not part of the default run):
#   corners      -> OpenROAD: timing and power of one checkpoint (default
#                   6_cts, e.g. CHECKPOINT=7_grt) at the typ, fast and slow
#                   corner (scripts/or_corners.tcl)
#
# Each stage is a function below (run_<stage>), calling its own script in
# scripts/.
#
# Optional environment variables:
#   YOSYS      Yosys executable          (default: yosys)
#   STA        OpenSTA executable        (default: sta)
#   OPENROAD   OpenROAD executable       (default: openroad)
#   KLAYOUT    KLayout executable        (default: klayout)
#   KLAYOUT_PYTHON  Python with the klayout package, for the PDK DRC / LVS
#                   scripts (default: /opt/klayout-venv/bin/python, from
#                   scripts/install_klayout.sh); they call 'klayout' from PATH
#   DRC_PARTS  DRC processes in parallel (default: 4; each needs 2-3 GB RAM)
#   EQY        Yosys EQY executable      (default: eqy, OSS CAD Suite)
#   LEC_JOBS   LEC proofs in parallel    (default: all CPU cores)
#   TOP        top-level module          (default: soc)
#   BUILD_DIR  output directory          (default: <this dir>/build)
#   PDK_ROOT   PDK install directory     (default: /opt/pdks)
#   CLK_PERIOD_PS  target clock period   (default: 7000 = 143 MHz)
#                  (synthesis only; STA takes the clocks from constraints/soc.sdc)
#   STA_CORNERS    corners for STA       (default: "typ slow")
#   PADS           1: whole chip with I/O pad ring, top chip_top
#                     (chip/chip_top.v around the synthesized soc)
#                  0: core only (block level), pins at the die edge
#                  (default: 1, place & route stages)
#   DIE_SIZE       die edge length in um (default: 2480 with pads, else 1800)
#   CORE_MARGIN    die-to-core margin um (default: 370 with pads, else 30)
# =============================================================================

set -euo pipefail

# Anchor directories to script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Settings shared by all stages (read by the tool scripts via env)
export SCRIPT_DIR REPO_ROOT
export TOP="${TOP:-soc}"
export BUILD_DIR="${BUILD_DIR:-${SCRIPT_DIR}/build}"
export PDK_ROOT="${PDK_ROOT:-/opt/pdks}"
export CLK_PERIOD_PS="${CLK_PERIOD_PS:-7000}"
YOSYS="${YOSYS:-yosys}"
STA="${STA:-sta}"
OPENROAD="${OPENROAD:-openroad}"
KLAYOUT="${KLAYOUT:-klayout}"
KLAYOUT_PYTHON="${KLAYOUT_PYTHON:-/opt/klayout-venv/bin/python}"
DRC_PARTS="${DRC_PARTS:-4}"
EQY="${EQY:-eqy}"
LEC_JOBS="${LEC_JOBS:-$(nproc)}"
STA_CORNERS="${STA_CORNERS:-typ slow}"

ALL_STAGES=(synth sta floorplan pdn pins place repair cts grt drt final lec gds drc lvs report)

# -----------------------------------------------------------------------------
# Stages
# -----------------------------------------------------------------------------

run_synth() {
   mkdir -p "${BUILD_DIR}/synth"
   "${YOSYS}" -m slang \
      -c "${SCRIPT_DIR}/scripts/yosys_synth.tcl" \
      -l "${BUILD_DIR}/synth/yosys.log"
}

run_sta() {
   # One OpenSTA run per corner, each with its own reports and log
   for corner in ${STA_CORNERS}; do
      mkdir -p "${BUILD_DIR}/sta/${corner}"
      STA_CORNER="${corner}" "${STA}" -no_splash -exit \
         "${SCRIPT_DIR}/scripts/sta.tcl" \
         2>&1 | tee "${BUILD_DIR}/sta/${corner}/sta.log"
   done
}

# Every OpenROAD stage: one script, one checkpoint (build/pnr/<n>_<stage>.odb),
# reports in build/pnr/reports/<n>_<stage>/, log in build/pnr/<stage>.log
run_openroad() {
   local stage="$1"
   mkdir -p "${BUILD_DIR}/pnr"
   # offscreen: allows layout images (save_image) without a display
   QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" \
   "${OPENROAD}" -no_splash -exit \
      "${SCRIPT_DIR}/scripts/or_${stage}.tcl" \
      2>&1 | tee "${BUILD_DIR}/pnr/${stage}.log"
}

# Corner check: one OpenROAD run per corner (the liberty files differ)
run_corners() {
   mkdir -p "${BUILD_DIR}/pnr"
   for corner in typ fast slow; do
      PNR_CORNER="${corner}" QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" \
      "${OPENROAD}" -no_splash -exit \
         "${SCRIPT_DIR}/scripts/or_corners.tcl" \
         2>&1 | tee "${BUILD_DIR}/pnr/corners_${corner}.log"
   done
}

# Final stage: extraction + STA, one OpenROAD run per corner (the liberty
# files differ; the extraction is the same and takes only seconds)
run_final() {
   mkdir -p "${BUILD_DIR}/pnr"
   for corner in typ fast slow; do
      PNR_CORNER="${corner}" QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" \
      "${OPENROAD}" -no_splash -exit \
         "${SCRIPT_DIR}/scripts/or_final.tcl" \
         2>&1 | tee "${BUILD_DIR}/pnr/final_${corner}.log"
   done
}

# GDS stage: five steps, each with its own output file in build/gds/, so
# every step can be looked at in KLayout:
#   1. <top>.def         routed layout from OpenROAD (+ libraries.txt)
#   2. <top>_merged.gds  DEF + library cell layouts
#   3. <top>_seal.gds    + seal ring (whole chip only)
#   4. <top>.gds         + fill: the file for the fab
#   5. <top>.png         picture of the final layout
run_gds() {
   local dir="${BUILD_DIR}/gds"
   local top="${TOP}"
   [ "${PADS:-1}" = 1 ] && top="chip_top"
   local pdk="${PDK_ROOT}/IHP-Open-PDK"
   local kl="${pdk}/ihp-sg13g2/libs.tech/klayout"
   mkdir -p "${dir}"

   # KLayout finds the PDK technology (sg13g2) and its PCell library
   # (SG13_dev: seal ring, fill cells) through KLAYOUT_PATH. KLAYOUT_HOME:
   # own settings folder, so personal KLayout settings do not interfere.
   export KLAYOUT_PATH="${kl}:${kl}/tech"
   export KLAYOUT_HOME="${dir}/.klayout"

   echo "--- GDS step 1: DEF export (OpenROAD)"
   "${OPENROAD}" -no_splash -exit "${SCRIPT_DIR}/scripts/or_gds.tcl" \
      2>&1 | tee "${dir}/def.log"

   echo "--- GDS step 2: merge with the cell layouts (KLayout)"
   "${KLAYOUT}" -zz -r "${SCRIPT_DIR}/scripts/kl_gds.py" \
      -rd tech_file="${kl}/tech/sg13g2.lyt" \
      -rd def_file="${dir}/${top}.def" \
      -rd libraries="${dir}/libraries.txt" \
      -rd top="${top}" \
      -rd out="${dir}/${top}_merged.gds" \
      2>&1 | tee "${dir}/merge.log"

   # Die size from the DEF (DIEAREA ( x0 y0 ) ( x1 y1 ), in DEF units)
   local size
   size="$(awk '/^UNITS DISTANCE MICRONS/ {u = $4}
                /^DIEAREA/ {print ($7 - $3) / u, ($8 - $4) / u; exit}' "${dir}/${top}.def")"
   local width="${size% *}" length="${size#* }"

   local unfilled="${dir}/${top}_merged.gds"
   if [ "${PADS:-1}" = 1 ]; then
      echo "--- GDS step 3: seal ring ${width} x ${length} um (PDK sealring.py)"
      "${KLAYOUT}" -n sg13g2 -zz -r "${kl}/tech/scripts/sealring.py" \
         -rd width="${width}" -rd length="${length}" \
         -rd input="${dir}/${top}_merged.gds" -rd output="${dir}/${top}_seal.gds" \
         2>&1 | tee "${dir}/seal.log"
      unfilled="${dir}/${top}_seal.gds"
   fi

   # The PDK fill scripts, with our metal fill distances (scripts/kl_fill.py)
   echo "--- GDS step 4: fill (PDK fill scripts, about 25 min, needs about 23 GB RAM)"
   "${KLAYOUT}" -n sg13g2 -zz -r "${SCRIPT_DIR}/scripts/kl_fill.py" \
      -rd pdk_dir="${pdk}/ihp-sg13g2" \
      -rd output_file="${dir}/${top}.gds" "${unfilled}" \
      2>&1 | tee "${dir}/fill.log"
   [ -s "${dir}/${top}.gds" ] || { echo "GDS not written: ${dir}/${top}.gds"; exit 1; }

   echo "--- GDS step 5: picture of the layout"
   "${KLAYOUT}" -zz -r "${SCRIPT_DIR}/scripts/kl_image.py" \
      -rd gds="${dir}/${top}.gds" -rd lyp="${kl}/tech/sg13g2.lyp" \
      -rd out="${dir}/${top}.png" 2>&1 | grep -v -e psutil -e tkinter || true
   echo "GDS: ${dir}/${top}.gds"
}

# DRC stage: the PDK rule deck checks every shape of the final GDS.
#   --minimum_drc: the rule set IHP checks before a tape-out (precheck)
#   --mp: the rule deck is split into parts, run as parallel KLayout processes
# Output in build/drc/: <top>_<top>_full.lyrdb (all markers, for KLayout's
# Marker Browser), one log per rule table, summary.rpt (violations per rule).
# run_drc.py ends with an error if there are violations; the stage goes on
# and writes the summary (the violations are a result, not a crash).
run_drc() {
   local dir="${BUILD_DIR}/drc"
   local top="${TOP}"
   [ "${PADS:-1}" = 1 ] && top="chip_top"
   local kl="${PDK_ROOT}/IHP-Open-PDK/ihp-sg13g2/libs.tech/klayout"
   local gds="${BUILD_DIR}/gds/${top}.gds"
   [ -f "${gds}" ] || { echo "GDS not found: ${gds} (run ./run.sh gds first)"; exit 1; }
   [ -x "${KLAYOUT_PYTHON}" ] || { echo "Python not found: ${KLAYOUT_PYTHON} (scripts/install_klayout.sh or set KLAYOUT_PYTHON)"; exit 1; }
   rm -rf "${dir}"
   mkdir -p "${dir}"
   export KLAYOUT_PATH="${kl}:${kl}/tech"
   export KLAYOUT_HOME="${dir}/.klayout"

   echo "--- DRC: ${gds} (PDK minimum rule set, ${DRC_PARTS} parts in parallel)"
   "${KLAYOUT_PYTHON}" "${kl}/tech/drc/run_drc.py" \
      --path="${gds}" --topcell="${top}" --run_dir="${dir}" \
      --minimum_drc --mp="${DRC_PARTS}" \
      2>&1 | tee "${dir}/drc.log" || true

   local db="${dir}/${top}_${top}_full.lyrdb"
   [ -f "${db}" ] || { echo "DRC result not found: ${db} (see ${dir}/drc.log)"; exit 1; }
   python3 "${SCRIPT_DIR}/scripts/drc_summary.py" "${db}" "${dir}/summary.rpt"
}

# LEC stage: logic equivalence check (Yosys EQY) of the synthesis netlist
# (gold) and the final netlist after place & route (gate). OpenROAD changes
# the netlist: buffers, resized cells, swapped pins, cloned gates, clock tree,
# hold delay cells, antenna diodes. LEC proves that the function is still the
# same. The cell functions come from the liberty file (read_liberty); SRAMs
# and pads are black boxes. Cells without logic (fillers, decaps, antenna
# diodes, bond pads, pad ring corners / fillers / power pads) are removed
# from the gate netlist first. EQY cuts both designs at the signals with the
# same name (flip-flops keep their names in OpenROAD) and proves every piece
# (partition) with a SAT solver.
# Output in build/lec/: lec.eqy (the generated configuration), eqy.log,
# summary.rpt, failed/ (only if a partition failed). The EQY work folder
# (several GB) is deleted.
run_lec() {
   local dir="${BUILD_DIR}/lec"
   local libs_ref="${PDK_ROOT}/IHP-Open-PDK/ihp-sg13g2/libs.ref"
   local gold="${BUILD_DIR}/synth/${TOP}_netlist.v"
   local gate="${BUILD_DIR}/pnr/9_final.v"
   local top="${TOP}"
   [ "${PADS:-1}" = 1 ] && top="chip_top"
   for f in "${gold}" "${gate}"; do
      [ -f "${f}" ] || { echo "Netlist not found: ${f} (run ./run.sh synth ... final first)"; exit 1; }
   done
   rm -rf "${dir}"
   mkdir -p "${dir}"

   # Libraries: cell functions (standard cells), black boxes (SRAM, pads)
   local read_libs
   read_libs="read_liberty -ignore_miss_func ${libs_ref}/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p20V_25C.lib
read_liberty -lib ${libs_ref}/sg13g2_sram/lib/RM_IHPSG13_1P_1024x64_c2_bm_bist_typ_1p20V_25C.lib
read_liberty -lib ${libs_ref}/sg13g2_sram/lib/RM_IHPSG13_1P_2048x64_c2_bm_bist_typ_1p20V_25C.lib
read_liberty -lib ${libs_ref}/sg13g2_sram/lib/RM_IHPSG13_2P_64x32_c2_typ_1p20V_25C.lib
read_liberty -lib ${libs_ref}/sg13g2_io/lib/sg13g2_io_typ_1p2V_3p3V_25C.lib
read_verilog -lib <<EOT
module bondpad_70x70(inout pad); endmodule
EOT"
   local read_chip=""
   [ "${PADS:-1}" = 1 ] && read_chip="read_verilog -sv ${SCRIPT_DIR}/chip/chip_top.v"

   cat > "${dir}/lec.eqy" <<EOF
# Generated by run.sh (stage lec)

[gold]
${read_libs}
read_verilog ${gold}
${read_chip}
hierarchy -top ${top}
flatten -separator /
hierarchy -top ${top} -purge_lib

[gate]
${read_libs}
read_verilog ${gate}
hierarchy -top ${top}
flatten
delete t:sg13g2_fill_* t:sg13g2_decap_* t:sg13g2_antennanp t:bondpad_70x70
delete t:sg13g2_Corner t:sg13g2_Filler* t:sg13g2_IOPadVdd t:sg13g2_IOPadVss t:sg13g2_IOPadIOVdd t:sg13g2_IOPadIOVss
hierarchy -top ${top} -purge_lib

[strategy sat]
use sat
depth 5
EOF

   echo "--- LEC: ${gold} (gold) vs ${gate} (gate), EQY with ${LEC_JOBS} jobs"
   local rc=0
   ( cd "${dir}" && "${EQY}" -f -j "${LEC_JOBS}" lec.eqy > eqy.log 2>&1 ) || rc=$?

   # Summary, then delete the large work folder (keep failed partitions)
   local proved failed
   proved=$(grep -c "Successfully proved equivalence of partition" "${dir}/eqy.log" || true)
   failed=$(grep -E "Failed to prove equivalence of partition" "${dir}/eqy.log" | sed 's/.*partition //' || true)
   {
      echo "LEC: ${gold##*/} (gold, synthesis) vs ${gate##*/} (gate, after place & route)"
      if grep -q "DONE (PASS" "${dir}/eqy.log"; then
         echo "Result: EQUIVALENT (${proved} partitions proved)"
      else
         echo "Result: NOT PROVEN (EQY return code ${rc}, ${proved} partitions proved)"
         [ -n "${failed}" ] && { echo "Failed partitions:"; echo "${failed}" | sed 's/^/   /'; }
         echo "Details: ${dir}/eqy.log"
      fi
      grep -E "summary: Elapsed clock time" "${dir}/eqy.log" | sed 's/.*summary: /Runtime: /'
   } > "${dir}/summary.rpt"
   if [ -d "${dir}/lec" ]; then
      local p
      # a failed partition: <name>.sv (readable Verilog of both sides), .il, ...
      for p in ${failed}; do
         mkdir -p "${dir}/failed"
         mv "${dir}/lec/partitions/${p}".* "${dir}/failed/" 2>/dev/null || true
      done
      rm -rf "${dir}/lec"
   fi
   cat "${dir}/summary.rpt"
}

# LVS stage: layout versus schematic. KLayout extracts the circuit from the
# GDS (transistors from the layers, connections from metal and vias) and
# compares it with the reference netlist from OpenROAD.
#   1. reference netlist: scripts/or_lvs.tcl -> build/lvs/<top>.cdl
#   2. rule deck: copy of the PDK deck with the IHP pads and SRAM macros as
#      black boxes (scripts/lvs_deck.py) -> build/lvs/<top>.lvs
#   3. extraction and comparison (KLayout, about 2.5 h, about 5 GB RAM),
#      with the same settings as the PDK script run_lvs.py
#   4. summary per circuit (scripts/lvs_summary.py) -> build/lvs/summary.rpt
# Output also: <top>.lvsdb (both netlists and their cross reference, for
# KLayout's netlist browser), <top>_extracted.cir, <top>.log.
run_lvs() {
   local dir="${BUILD_DIR}/lvs"
   local top="${TOP}"
   [ "${PADS:-1}" = 1 ] && top="chip_top"
   local gds="${BUILD_DIR}/gds/${top}.gds"
   local deck="${PDK_ROOT}/IHP-Open-PDK/ihp-sg13g2/libs.tech/klayout/tech/lvs/sg13g2.lvs"
   [ -f "${gds}" ] || { echo "GDS not found: ${gds} (run ./run.sh gds first)"; exit 1; }
   [ -x "${KLAYOUT_PYTHON}" ] || { echo "Python not found: ${KLAYOUT_PYTHON} (scripts/install_klayout.sh or set KLAYOUT_PYTHON)"; exit 1; }
   rm -rf "${dir}"
   mkdir -p "${dir}"

   echo "--- LVS step 1: reference netlist (OpenROAD write_cdl)"
   "${OPENROAD}" -no_splash -exit "${SCRIPT_DIR}/scripts/or_lvs.tcl" \
      2>&1 | tee "${dir}/cdl.log"

   echo "--- LVS step 2: rule deck with black boxes"
   python3 "${SCRIPT_DIR}/scripts/lvs_deck.py" "${deck}" "${dir}/${top}.lvs"

   echo "--- LVS step 3: extraction and comparison (KLayout, about 2.5 h)"
   ( cd "${dir}" && "${KLAYOUT}" -b -r "${dir}/${top}.lvs" \
      -rd run_mode=deep -rd no_net_names=false -rd spice_comments=false \
      -rd net_only=false -rd top_lvl_pins=false -rd no_simplify=false \
      -rd no_series_res=false -rd no_parallel_res=false -rd combine_devices=false \
      -rd disable_tap_extraction=false -rd purge=false -rd purge_nets=false \
      -rd purge_devices=false -rd ignore_top_ports_mismatch=false -rd 'implicit_nets=""' \
      -rd topcell="${top}" -rd input="${gds}" -rd schematic="${dir}/${top}.cdl" \
      -rd report="${dir}/${top}.lvsdb" -rd log="${dir}/${top}.log" \
      -rd target_netlist="${dir}/${top}_extracted.cir" \
      > "${dir}/klayout.log" 2>&1 ) || true
   [ -f "${dir}/${top}.lvsdb" ] || { echo "LVS result not found (see ${dir}/klayout.log)"; exit 1; }

   echo "--- LVS step 4: summary"
   "${KLAYOUT_PYTHON}" "${SCRIPT_DIR}/scripts/lvs_summary.py" \
      "${dir}/${top}.lvsdb" "${dir}/${top}.log" "${dir}/summary.rpt"
}

# Report stage: collect the results (scripts/report.py), then pack them into
# one archive. The versions of tools, PDK and flow go into the report, so
# every result can be traced back.
run_report() {
   local top="${TOP}"
   [ "${PADS:-1}" = 1 ] && top="chip_top"
   local commit
   commit="$(git -C "${SCRIPT_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
   git -C "${SCRIPT_DIR}" diff --quiet HEAD -- . 2>/dev/null || commit="${commit}-modified"
   local orfs
   orfs="$(basename "$(readlink -f "${PDK_ROOT}/ORFS-ihp-sg13g2")")"

   VERSION_FLOW="${commit}" \
   VERSION_PDK="$(git -C "${PDK_ROOT}/IHP-Open-PDK" rev-parse --short HEAD 2>/dev/null || echo '?')" \
   VERSION_ORFS="${orfs}" \
   VERSION_YOSYS="$("${YOSYS}" -V 2>/dev/null | head -1 || echo '?')" \
   VERSION_OPENROAD="$("${OPENROAD}" -version 2>/dev/null | head -1 || echo '?')" \
   VERSION_KLAYOUT="$("${KLAYOUT}" -b -v 2>/dev/null | head -1 || echo '?')" \
   python3 "${SCRIPT_DIR}/scripts/report.py" "${BUILD_DIR}" "${top}" "${SCRIPT_DIR}"

   local archive="${BUILD_DIR}/report_${top}_$(date +%Y-%m-%d)_${commit}.tar.gz"
   tar -czf "${archive}" -C "${BUILD_DIR}" report
   echo "Report:  ${BUILD_DIR}/report/summary.md"
   echo "Archive: ${archive} ($(du -h "${archive}" | cut -f1))"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

if [ $# -eq 0 ]; then
   STAGES=("${ALL_STAGES[@]}")
else
   STAGES=("$@")
fi

echo "========================================================"
echo " Starting ASIC flow (IHP SG13G2)"
echo " Top:        ${TOP}"
echo " Repo Root:  ${REPO_ROOT}"
echo " Build Dir:  ${BUILD_DIR}"
echo " PDK Root:   ${PDK_ROOT}"
echo " Clock:      ${CLK_PERIOD_PS} ps"
echo " Stages:     ${STAGES[*]}"
echo "========================================================"

# Runtime of every stage, in build/runtimes.txt ("stage seconds", the last
# run of each stage; shown in the report)
record_runtime() {
   local stage="$1" seconds="$2" file="${BUILD_DIR}/runtimes.txt"
   mkdir -p "${BUILD_DIR}"
   touch "${file}"
   grep -v "^${stage} " "${file}" > "${file}.tmp" || true
   echo "${stage} ${seconds}" >> "${file}.tmp"
   mv "${file}.tmp" "${file}"
}

for stage in "${STAGES[@]}"; do
   start=$(date +%s)
   case "${stage}" in
      synth) run_synth ;;
      sta)   run_sta ;;
      floorplan) run_openroad floorplan ;;
      pdn)       run_openroad pdn ;;
      pins)      run_openroad pins ;;
      place)     run_openroad place ;;
      repair)    run_openroad repair ;;
      cts)       run_openroad cts ;;
      grt)       run_openroad grt ;;
      drt)       run_openroad drt ;;
      final)     run_final ;;
      gds)       run_gds ;;
      drc)       run_drc ;;
      lec)       run_lec ;;
      lvs)       run_lvs ;;
      report)    run_report ;;
      corners)   run_corners ;;
      *)     echo "Unknown stage: ${stage} (available: ${ALL_STAGES[*]} corners)"; exit 1 ;;
   esac
   [ "${stage}" = report ] || record_runtime "${stage}" $(( $(date +%s) - start ))
done
