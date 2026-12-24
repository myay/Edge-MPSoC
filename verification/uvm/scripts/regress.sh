#!/bin/bash
# ============================================================================
# UVM regression: builds the UVM testbench with the stub accelerator and with
# the BNN core in each layout candidate of the paper (OS 8/64, WS 8/64,
# WS 8/128 split+xbuf+wpre, WS 16/64 split+wpre, WS 16/128 split+xbuf+wpre),
# runs the directed tests and the random NPU tests with several seeds, prints
# one line per run and the merged functional coverage of all runs.
# BNN_CFGS="bnn_ws16x128" limits the BNN builds (see run_soc_tb.sh).
#
# Usage (from anywhere in the repository):
#   verification/uvm/scripts/regress.sh [num_seeds] [jobs_per_seed] [bnn_jobs_per_seed]
#   verification/uvm/scripts/regress.sh            # 5 seeds x 20 jobs (stub), x 10 jobs (BNN)
#   verification/uvm/scripts/regress.sh 10 50 20   # 10 seeds x 50 jobs (stub), x 20 jobs (BNN)
#
# Output: regress_out/<run>/sim.log and coverage.dat per run.
# Exit code: 0 if all runs pass, 1 otherwise (usable in CI).
# A failing random run is reproduced with its seed, e.g.
#   ./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=20 +verilator+seed+3
#   ./run_soc_tb.sh uvm bnn_ws8x64 +UVM_TESTNAME=npu_bnn_rand_test +NUM_JOBS=10 +verilator+seed+3
# ============================================================================
set -u

num_seeds=${1:-5}
num_jobs=${2:-20}
bnn_jobs=${3:-10}

root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root" || exit 1
out="$root/regress_out"

rm -rf "$out"
mkdir -p "$out"

# ---- 1. builds (run_soc_tb.sh builds and runs the default test) ----
# stub -> obj_dir_uvm; BNN layout candidates of the paper -> obj_dir_uvm_<config>
bnn_cfgs="${BNN_CFGS:-bnn_os8x64 bnn_ws8x64 bnn_ws8x128 bnn_ws16x64 bnn_ws16x128}"
for b in stub $bnn_cfgs; do
    echo "Building the UVM testbench ($b) ..."
    if [ "$b" = stub ]; then opt=""; dir=obj_dir_uvm; else opt=$b; dir=obj_dir_uvm_$b; fi
    # shellcheck disable=SC2086  # opt is empty or one word
    if ! ./run_soc_tb.sh uvm $opt +UVM_NO_RELNOTES > "$out/build_$b.log" 2>&1 ||
       [ ! -x "$root/$dir/Vsoc_uvm_tb" ]; then
        echo "BUILD FAILED, see $out/build_$b.log"
        exit 1
    fi
done

# ---- 2. the runs: name, build and plusargs ----
runs=("soc_sram     stub +UVM_TESTNAME=soc_sram_read_write_test"
      "npu_smoke    stub +UVM_TESTNAME=npu_stub_smoke_test"
      "npu_corner   stub +UVM_TESTNAME=npu_stub_corner_test")
for s in $(seq 1 "$num_seeds"); do
    runs+=("npu_rand_s$s stub +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=$num_jobs +verilator+seed+$s")
done
for b in $bnn_cfgs; do
    c=${b#bnn_}
    runs+=("${c}_smoke  $b +UVM_TESTNAME=npu_bnn_smoke_test"
           "${c}_corner $b +UVM_TESTNAME=npu_bnn_corner_test")
    for s in $(seq 1 "$num_seeds"); do
        runs+=("${c}_rand_s$s $b +UVM_TESTNAME=npu_bnn_rand_test +NUM_JOBS=$bnn_jobs +verilator+seed+$s")
    done
done

# ---- 3. run each in its own folder (coverage.dat is written to the cwd) ----
fails=0
printf "\n%-18s %-6s %s\n" "run" "result" "details"
for r in "${runs[@]}"; do
    read -r name build args <<< "$r"
    if [ "$build" = stub ]; then sim="$root/obj_dir_uvm/Vsoc_uvm_tb"; else sim="$root/obj_dir_uvm_$build/Vsoc_uvm_tb"; fi
    mkdir -p "$out/$name"
    # shellcheck disable=SC2086  # args must be split into separate plusargs
    (cd "$out/$name" && "$sim" $args +UVM_NO_RELNOTES > sim.log 2>&1)
    log="$out/$name/sim.log"

    # pass: report summary reached, no UVM errors or fatals
    if grep -q "UVM Report Summary" "$log" &&
	    grep -q "^UVM_ERROR :    0" "$log" &&
	    grep -q "^UVM_FATAL :    0" "$log"; then
        result="PASS"
    else
        result="FAIL"
        fails=$((fails + 1))
    fi
    details=$(grep -o "[0-9]* job(s) checked: .*" "$log" | tail -1)
    printf "%-18s %-6s %s\n" "$name" "$result" "${details:--}"
done

# ---- 4. merged coverage of all runs ----
echo
python3 "$root/verification/uvm/scripts/cov_report.py" "$out"/*/coverage.dat

echo
if [ "$fails" -eq 0 ]; then
    echo "REGRESSION PASSED (${#runs[@]} runs)"
    exit 0
else
    echo "REGRESSION FAILED ($fails of ${#runs[@]} runs), logs in $out/<run>/sim.log"
    exit 1
fi
