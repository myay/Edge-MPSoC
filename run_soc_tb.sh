#!/bin/bash

#./run_soc_tb.sh                 # normal testbench
#./run_soc_tb.sh tb wf           # normal testbench + waveform
#./run_soc_tb.sh uvm             # UVM, default test from soc_uvm_tb.sv
#./run_soc_tb.sh uvm +UVM_TESTNAME=soc_sram_read_write_test wf

rm -rf obj_dir

# Set PULP_AXI_PATH if not already set in the environment
export UVM_HOME="/home/mikail/digital-design/uvm/uvm-verilator/src"

mode="tb"
case "${1:-}" in
    tb|uvm) mode="$1"; shift ;;
esac

case "${mode}" in
    tb)  tb_top_name=soc_tb;     filelists=(-f sources.f) ;;
    uvm) tb_top_name=soc_uvm_tb; filelists=(-f sources.f -f verification/uvm/uvm.f) ;;
    *)   echo "Usage: $0 [tb|uvm] [wf] [+plusargs]"; exit 1 ;;
esac

# remaining arguments: "wf" or plusargs for the simulation (e.g. +UVM_TESTNAME=...)
wave=0
plusargs=()
for a in "$@"; do
    case "$a" in
        wf) wave=1 ;;
        +*) plusargs+=("$a") ;;
    esac
done

obj_dir="obj_dir_${mode}"
rm -rf "${obj_dir}"

printf "\n\nMode:       %s\nTop module: %s\nUVM Home:   %s\n\n" "${mode}" "${tb_top_name}" "${UVM_HOME}"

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
