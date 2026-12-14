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
#                   KLayout (scripts/kl_gds.py), seal ring (with pads) and
#                   metal / active fill (PDK scripts sealring.py, filler.py)
#
# Checks (not part of the default run):
#   corners      -> OpenROAD: timing and power of one checkpoint (default
#                   6_cts, e.g. CHECKPOINT=7_grt) at the typ, fast and slow
#                   corner (scripts/or_corners.tcl)
#
# Later stages (DRC, LVS) are added here as further functions, each calling
# its own script in scripts/.
#
# Optional environment variables:
#   YOSYS      Yosys executable          (default: yosys)
#   STA        OpenSTA executable        (default: sta)
#   OPENROAD   OpenROAD executable       (default: openroad)
#   KLAYOUT    KLayout executable        (default: klayout)
#   TOP        top-level module          (default: soc)
#   BUILD_DIR  output directory          (default: <this dir>/build)
#   PDK_ROOT   PDK install directory     (default: /opt/pdks)
#   CLK_PERIOD_PS  target clock period   (default: 10000 = 100 MHz)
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
export CLK_PERIOD_PS="${CLK_PERIOD_PS:-10000}"
YOSYS="${YOSYS:-yosys}"
STA="${STA:-sta}"
OPENROAD="${OPENROAD:-openroad}"
KLAYOUT="${KLAYOUT:-klayout}"
STA_CORNERS="${STA_CORNERS:-typ slow}"

ALL_STAGES=(synth sta floorplan pdn pins place repair cts grt drt final gds)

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

# GDS stage: four steps, each with its own output file in build/gds/, so
# every step can be looked at in KLayout:
#   1. <top>.def         routed layout from OpenROAD (+ libraries.txt)
#   2. <top>_merged.gds  DEF + library cell layouts
#   3. <top>_seal.gds    + seal ring (whole chip only)
#   4. <top>.gds         + fill: the file for the fab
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

   # filler.py finds its fill scripts through PDK_ROOT/PDK (PDK layout)
   echo "--- GDS step 4: fill (PDK filler.py)"
   PDK_ROOT="${pdk}" PDK=ihp-sg13g2 \
   "${KLAYOUT}" -n sg13g2 -zz -r "${kl}/tech/scripts/filler.py" \
      -rd output_file="${dir}/${top}.gds" "${unfilled}" \
      2>&1 | tee "${dir}/fill.log"
   [ -s "${dir}/${top}.gds" ] || { echo "GDS not written: ${dir}/${top}.gds"; exit 1; }
   echo "GDS: ${dir}/${top}.gds"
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

for stage in "${STAGES[@]}"; do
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
      corners)   run_corners ;;
      *)     echo "Unknown stage: ${stage} (available: ${ALL_STAGES[*]} corners)"; exit 1 ;;
   esac
done
