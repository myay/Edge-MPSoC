#!/bin/bash
# =============================================================================
# BNN core performance in the SoC for one layer (DAEBI workload), see
# bnn_perf_tb.sv. Builds one simulation per configuration (in parallel).
#
# Usage:  verification/perf/run_bnn_perf.sh            grid (OS/WS x M x N)
#         verification/perf/run_bnn_perf.sh 0 8 64     one configuration (dataflow M N)
# Output: build/bnn_perf/<config>/sim.log, summary in build/bnn_perf/perf.csv
# =============================================================================
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${DIR}/../.." && pwd)"
OUT="${BUILD_DIR:-${REPO}/build}/bnn_perf"
JOBS="${PERF_JOBS:-8}"
mkdir -p "${OUT}"

# filelist of the SoC without test benches and UVM
FL="${OUT}/sources_perf.f"
grep -v -E "uvm|soc_tb\.sv|cpu_bfm_if" "${REPO}/sources.f" | sed "s#^\./#${REPO}/#; s#+incdir+\./#+incdir+${REPO}/#; s#+incdir+\([a-z]\)#+incdir+${REPO}/\1#" > "${FL}"

run_one() {   # dataflow M N
   local df=$1 m=$2 n=$3
   local dir="${OUT}/df${df}_m${m}_n${n}"
   mkdir -p "${dir}"
   ( cd "${dir}" && verilator --binary --timing -j 4 -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT \
        +define+NPU_NO_DEBUG_PRINTS --timescale 1ns/1ps \
        --top-module bnn_perf_tb -GM=${m} -GN=${n} -GDATAFLOW=${df} \
        --Mdir obj "${REPO}/config.vlt" -f "${FL}" "${DIR}/bnn_perf_tb.sv" > build.log 2>&1 \
     && ./obj/Vbnn_perf_tb > sim.log 2>&1 ) || { echo "FAILED df=${df} M=${m} N=${n} (${dir})"; return 1; }
   grep "^PERF," "${dir}/sim.log" || { echo "NO RESULT df=${df} M=${m} N=${n} (${dir}/sim.log)"; return 1; }
}

if [ $# -eq 3 ]; then run_one "$@"; exit $?; fi

: > "${OUT}/perf.csv"
for df in 0 1; do
   for n in 64 128 256 512; do
      for m in 1 2 4 8; do
         while [ "$(jobs -rp | wc -l)" -ge "${JOBS}" ]; do sleep 5; done
         run_one ${df} ${m} ${n} >> "${OUT}/perf.csv" &
      done
   done
done
wait
grep -h "^PERF_HDR" "${OUT}"/df*/sim.log | head -1 | sed 's/^PERF_HDR,//' > "${OUT}/perf_sorted.csv"
grep -h "^PERF," "${OUT}/perf.csv" | sed 's/^PERF,//' | sort -t, -k1,1 -k3,3n -k2,2n >> "${OUT}/perf_sorted.csv"
cat "${OUT}/perf_sorted.csv"
grep -v "^PERF," "${OUT}/perf.csv" || true
