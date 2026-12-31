#!/bin/bash

#./run_soc_tb.sh                 # normal testbench
#./run_soc_tb.sh tb wf           # normal testbench + waveform
#./run_soc_tb.sh uvm             # UVM, default test from soc_uvm_tb.sv
#./run_soc_tb.sh uvm +UVM_TESTNAME=soc_sram_read_write_test wf
#./run_soc_tb.sh uvm debug       # with the RTL debug prints (DEBUG_PRINT)
#./run_soc_tb.sh uvm cov         # with code coverage of the own RTL (obj_dir_uvm/coverage.dat)
#./run_soc_tb.sh fw +FIRMWARE=firmware/build/boot_test.hex   # PicoRV32 runs a program (make -C firmware)
#./run_soc_tb.sh fw BOTH +FIRMWARE=firmware/build/cv32_host_test.hex   # PicoRV32 loads and runs the CV32E40P
#./run_soc_tb.sh cv32 CV32E40P   # CV32E40P connection test, CV32E40P instead of the PicoRV32
#./run_soc_tb.sh cv32 BOTH       # CV32E40P connection test, PicoRV32 and CV32E40P
#./run_soc_tb.sh tb BOTH        # normal testbench with the CPU option BOTH (the CV32E40P stays stopped)
#./run_soc_tb.sh uvm BOTH +UVM_TESTNAME=cv32_ctrl_test   # UVM with the CV32E40P (model in obj_dir_uvm_BOTH)
#verification/uvm/scripts/regress.sh 5 20   # UVM regression: 5 seeds x 20 jobs

rm -rf obj_dir

# Set PULP_AXI_PATH if not already set in the environment
# an UVM_HOME set in the environment takes precedence over this default
export UVM_HOME="${UVM_HOME:-/home/mikail/digital-design/uvm/uvm-verilator/src}"

mode="tb"
vflags=()   # extra Verilator options (mode, debug)
case "${1:-}" in
    tb|uvm|fw|cv32) mode="$1"; shift ;;
esac

case "${mode}" in
    tb)  tb_top_name=soc_tb;     filelists=(-f sources.f) ;;
    uvm) tb_top_name=soc_uvm_tb; filelists=(-f sources.f -f verification/uvm/uvm.f)
         vflags+=(--coverage-user) ;;   # covergroup bins -> obj_dir_uvm/coverage.dat
    fw)  tb_top_name=soc_fw_tb;  filelists=(-f sources.f verification/firmware/soc_fw_tb.sv) ;;
    cv32) tb_top_name=cv32_smoke_tb; filelists=(-f sources.f modules/soc_top/cv32_smoke_tb.sv) ;;
    *)   echo "Usage: $0 [tb|uvm|fw|cv32] [PICORV32|CV32E40P|BOTH] [wf] [debug] [cov] [+plusargs]"; exit 1 ;;
esac

# remaining arguments: "wf", "debug" or plusargs for the simulation (e.g. +UVM_TESTNAME=...)
wave=0
plusargs=()
cpu=""
for a in "$@"; do
    case "$a" in
        wf)    wave=1; plusargs+=(+WAVES) ;;   # the UVM testbench dumps only with +WAVES
        debug) vflags+=(-DDEBUG_PRINT) ;;   # compile the RTL debug prints in
        # CPU option of the SoC (soc.sv parameter Cpu; all modes)
        PICORV32|CV32E40P|BOTH) vflags+=("-GCpu=\"$a\""); cpu="$a" ;;
        # code coverage (blocks, branches, toggles) of the own RTL only, see
        # verification/uvm/code_coverage.vlt; report: scripts/code_cov_report.py
        cov)   vflags+=(--coverage-line --coverage-toggle verification/uvm/code_coverage.vlt) ;;
        # the simulation runs in obj_dir_<mode>/: make a relative program path absolute
        +FIRMWARE=/*) plusargs+=("$a") ;;
        +FIRMWARE=*)  plusargs+=("+FIRMWARE=${PWD}/${a#+FIRMWARE=}") ;;
        +*)    plusargs+=("$a") ;;
    esac
done

# one model folder per CPU option: obj_dir_<mode> (default CPU) or
# obj_dir_<mode>_<CPU>, e.g. obj_dir_uvm_BOTH next to obj_dir_uvm
obj_dir="obj_dir_${mode}${cpu:+_${cpu}}"
rm -rf "${obj_dir}"

printf "\n\nMode:       %s\nTop module: %s\nUVM Home:   %s\nOptions:    %s\n\n" "${mode}" "${tb_top_name}" "${UVM_HOME}" "${vflags[*]}"

#printf "\n\n"
#printf "Top module: ${tb_top_name}\n"
#printf "File list:  ${filelist}\n\n"
#printf "UVM Home: ${UVM_HOME}\n"

verilator \
    --binary \
    --timing \
    --trace-fst \
    --timescale 1ns/1ps \
    --assert \
    -j 0 \
    -DUVM_NO_DPI \
    -DVM_TRACE_FST=1 \
    "${vflags[@]}" \
    -Wno-fatal \
    -Wno-CASTCONST \
    -Wno-CONSTRAINTIGN \
    -Wno-DECLFILENAME \
    -Wno-REALCVT \
    -Wno-STMTDLY \
    -Wno-UNDRIVEN \
    -Wno-UNOPTFLAT \
    -Wno-VARHIDDEN \
    -Wno-WIDTH \
    config.vlt \
    --Mdir "${obj_dir}" \
    --top-module "${tb_top_name}" \
    "${filelists[@]}" || exit 1

cd "${obj_dir}" || exit

./V${tb_top_name} "${plusargs[@]}"

if [ "${wave}" = 1 ]; then
    surfer dump.fst &
fi
