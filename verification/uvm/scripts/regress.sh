#!/bin/bash
# ============================================================================
# UVM regression: builds the UVM testbench once, runs the directed tests and
# the random NPU test with several seeds, prints one line per run and the
# merged functional coverage of all runs, and the code coverage of the own RTL
# (blocks, branches, toggles; annotated sources in regress_out/annotated/).
#
# Usage (from anywhere in the repository):
#   verification/uvm/scripts/regress.sh [num_seeds] [jobs_per_seed]
#   verification/uvm/scripts/regress.sh            # 5 seeds x 20 jobs
#   verification/uvm/scripts/regress.sh 10 50      # 10 seeds x 50 jobs
#
# Output: regress_out/<run>/sim.log and coverage.dat per run.
# Exit code: 0 if all runs pass, 1 otherwise (usable in CI).
# A failing random run is reproduced with its seed, e.g.
#   ./run_soc_tb.sh uvm +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=20 +verilator+seed+3
# ============================================================================
set -u

num_seeds=${1:-5}
num_jobs=${2:-20}

root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root" || exit 1
out="$root/regress_out"
sim="$root/obj_dir_uvm/Vsoc_uvm_tb"

rm -rf "$out"
mkdir -p "$out"

# ---- 1. build once (run_soc_tb.sh builds and runs the default test) ----
echo "Building the UVM testbench ..."
if ! ./run_soc_tb.sh uvm cov +UVM_NO_RELNOTES > "$out/build.log" 2>&1 || [ ! -x "$sim" ]; then
    echo "BUILD FAILED, see $out/build.log"
    exit 1
fi

# ---- 1b. firmware for the firmware tests (needs a RISC-V GCC) ----
fw_runs=()
if make -C "$root/firmware" > "$out/firmware.log" 2>&1; then
    fw_runs=("fw_boot     +UVM_TESTNAME=fw_test +FIRMWARE=$root/firmware/build/boot_test.hex"
             "fw_freertos +UVM_TESTNAME=fw_test +FIRMWARE=$root/firmware/build/freertos_demo.hex")
else
    echo "firmware not built (RISC-V GCC missing? see $out/firmware.log): firmware tests skipped"
fi

# ---- 2. the runs: name and plusargs ----
runs=("soc_sram    +UVM_TESTNAME=soc_sram_read_write_test"
      "npu_smoke   +UVM_TESTNAME=npu_stub_smoke_test"
      "npu_corner  +UVM_TESTNAME=npu_stub_corner_test"
      "npu_status  +UVM_TESTNAME=npu_status_test"
      "ds_status   +UVM_TESTNAME=sampler_status_test"
      "${fw_runs[@]}")
for s in $(seq 1 "$num_seeds"); do
    runs+=("npu_rand_s$s +UVM_TESTNAME=npu_stub_rand_test +NUM_JOBS=$num_jobs +verilator+seed+$s")
done

# ---- 3. run each in its own folder (coverage.dat is written to the cwd) ----
fails=0
printf "\n%-14s %-6s %s\n" "run" "result" "details"
for r in "${runs[@]}"; do
    read -r name args <<< "$r"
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
    details=$(grep -oE "[0-9]+ (job\(s\) checked:|status check\(s\),) .*|firmware exit code [0-9]+" "$log" | tail -1)
    printf "%-14s %-6s %s\n" "$name" "$result" "${details:--}"
done

# ---- 4. merged coverage of all runs ----
echo
python3 "$root/verification/uvm/scripts/cov_report.py" "$out"/*/coverage.dat

# ---- 5. code coverage of the own RTL (all runs together) ----
echo
python3 "$root/verification/uvm/scripts/code_cov_report.py" "$out"/*/coverage.dat
# annotated sources: every line with its hit count, uncovered points marked
verilator_coverage --annotate "$out/annotated" --annotate-min 1 \
		   "$out"/*/coverage.dat > "$out/annotate.log" 2>&1 &&
    echo "annotated sources: $out/annotated/ (uncovered points with %)"

echo
if [ "$fails" -eq 0 ]; then
    echo "REGRESSION PASSED (${#runs[@]} runs)"
    exit 0
else
    echo "REGRESSION FAILED ($fails of ${#runs[@]} runs), logs in $out/<run>/sim.log"
    exit 1
fi
