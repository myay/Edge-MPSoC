#!/bin/bash
# =============================================================================
# Equivalence test: original DMAs (modules/dma) vs. ASIC copies (asic/ihp130/dma)
#
# Usage:  asic/ihp130/sim/run_dma_equiv.sh [cycles]     (default 20000)
# Needs:  verilator (OSS CAD Suite), IHP PDK (PDK_ROOT, default /opt/pdks)
# Output: build/sim/ (PASS/FAIL at the end, exit code 1 on FAIL)
# =============================================================================
set -euo pipefail

CYCLES="${1:-20000}"
SIM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLOW_DIR="$(cd "${SIM_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${FLOW_DIR}/../.." && pwd)"
BUILD_DIR="${BUILD_DIR:-${FLOW_DIR}/build}/sim"
PDK_ROOT="${PDK_ROOT:-/opt/pdks}"
SRAM_V="${PDK_ROOT}/IHP-Open-PDK/ihp-sg13g2/libs.ref/sg13g2_sram/verilog"

mkdir -p "${BUILD_DIR}"

# Original and ASIC copy have the same module names. To load both, the ASIC
# copies get a suffix (only in build/sim, the files in the repo stay as they are).
for f in axi_dma_rd axi_dma_wr; do
   sed "s/^module ${f}\b/module ${f}_asic/" "${FLOW_DIR}/dma/${f}.sv" > "${BUILD_DIR}/${f}_asic.sv"
done

# -DFUNCTIONAL: IHP macro model without timing (behavioral core)
verilator --binary --timing -j 0 -DFUNCTIONAL \
   -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT \
   --top-module tb_dma_equiv --Mdir "${BUILD_DIR}/obj" \
   "${SIM_DIR}/tb_dma_equiv.sv" \
   "${REPO_ROOT}/modules/dma/axi_dma_rd.sv" \
   "${REPO_ROOT}/modules/dma/axi_dma_wr.sv" \
   "${BUILD_DIR}/axi_dma_rd_asic.sv" \
   "${BUILD_DIR}/axi_dma_wr_asic.sv" \
   "${FLOW_DIR}/sram/dma_fifo_mem_ihp.sv" \
   "${SRAM_V}/RM_IHPSG13_2P_64x32_c2.v" \
   "${SRAM_V}/RM_IHPSG13_2P_core_behavioral_ideal.v" \
   > "${BUILD_DIR}/build.log" 2>&1 \
   || { echo "Verilator build failed, see ${BUILD_DIR}/build.log"; exit 1; }

"${BUILD_DIR}/obj/Vtb_dma_equiv" +CYCLES="${CYCLES}" | tee "${BUILD_DIR}/sim.log" | grep -v "^- "
grep -q "^PASS" "${BUILD_DIR}/sim.log"
