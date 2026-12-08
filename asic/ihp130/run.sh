#!/usr/bin/env bash
# =============================================================================
# Edge-MPSoC ASIC flow (IHP SG13G2, 130 nm) - main RTL-to-GDS runner
#
# Usage: ./run.sh [stage ...]
#   no argument  -> run all stages in order
#   synth        -> Yosys synthesis (scripts/yosys_synth.tcl)
#   sta          -> static timing analysis with OpenSTA (scripts/sta.tcl)
#
# Later stages (floorplan, place, cts, route, gds) are added here as
# further functions, each calling its own script in scripts/.
#
# Optional environment variables:
#   YOSYS      Yosys executable          (default: yosys)
#   STA        OpenSTA executable        (default: sta)
#   TOP        top-level module          (default: soc)
#   BUILD_DIR  output directory          (default: <this dir>/build)
#   PDK_ROOT   PDK install directory     (default: /opt/pdks)
#   CLK_PERIOD_PS  target clock period   (default: 10000 = 100 MHz)
#                  (synthesis only; STA takes the clocks from constraints/soc.sdc)
#   STA_CORNERS    corners for STA       (default: "typ slow")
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
STA_CORNERS="${STA_CORNERS:-typ slow}"

ALL_STAGES=(synth sta)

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
      *)     echo "Unknown stage: ${stage} (available: ${ALL_STAGES[*]})"; exit 1 ;;
   esac
done
