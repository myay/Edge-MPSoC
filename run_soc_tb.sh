#!/bin/bash

#./run_soc_tb.sh                 # normal testbench
#./run_soc_tb.sh tb wf           # normal testbench + waveform
#./run_soc_tb.sh uvm             # UVM, default test from soc_uvm_tb.sv
#./run_soc_tb.sh uvm +UVM_TESTNAME=soc_sram_read_write_test wf
#./run_soc_tb.sh uvm debug       # with the RTL debug prints (DEBUG_PRINT)
#./run_soc_tb.sh uvm bnn +UVM_TESTNAME=npu_bnn_rand_test   # BNN core WS 16/128 (split, xbuf, wpre)
#./run_soc_tb.sh uvm bnn_os8x64 +UVM_TESTNAME=npu_bnn_rand_test   # another layout candidate
#./run_soc_tb.sh uvm -GBnnM=8 ...  # any parameter of the top module (Verilator -G)
#verification/uvm/scripts/regress.sh 5 20   # UVM regression: 5 seeds x 20 jobs

rm -rf obj_dir

# Set PULP_AXI_PATH if not already set in the environment
# an UVM_HOME set in the environment takes precedence over this default
export UVM_HOME="${UVM_HOME:-/home/mikail/digital-design/uvm/uvm-verilator/src}"

mode="tb"
vflags=()   # extra Verilator options (mode, debug)
case "${1:-}" in
    tb|uvm) mode="$1"; shift ;;
esac

case "${mode}" in
    tb)  tb_top_name=soc_tb;     filelists=(-f sources.f) ;;
    uvm) tb_top_name=soc_uvm_tb; filelists=(-f sources.f -f verification/uvm/uvm.f)
         vflags+=(--coverage-user) ;;   # covergroup bins -> obj_dir_uvm/coverage.dat
    *)   echo "Usage: $0 [tb|uvm] [wf] [debug] [bnn|bnn_<config>] [-G<param>=<value>] [+plusargs]"; exit 1 ;;
esac

# BNN core: the layout candidates of the paper (bnn = bnn_ws16x128);
# the UVM testbench uses the stub unless NpuBnn=1
bnn_preset() {
    case "$1" in
        bnn|bnn_ws16x128) echo "-GBnnM=16 -GBnnN=128 -GBnnDataflow=1 -GBnnSplit=1 -GBnnXbuf=1 -GBnnWpre=1" ;;
        bnn_ws16x64)      echo "-GBnnM=16 -GBnnN=64  -GBnnDataflow=1 -GBnnSplit=1 -GBnnXbuf=0 -GBnnWpre=1" ;;
        bnn_ws8x128)      echo "-GBnnM=8  -GBnnN=128 -GBnnDataflow=1 -GBnnSplit=1 -GBnnXbuf=1 -GBnnWpre=1" ;;
        bnn_ws8x64)       echo "-GBnnM=8  -GBnnN=64  -GBnnDataflow=1" ;;
        bnn_os8x64)       echo "-GBnnM=8  -GBnnN=64  -GBnnDataflow=0" ;;
    esac
}

# remaining arguments: "wf", "debug", "bnn", -G parameters or plusargs for
# the simulation (e.g. +UVM_TESTNAME=...)
wave=0
plusargs=()
obj_suffix=""
for a in "$@"; do
    case "$a" in
        wf)    wave=1; plusargs+=(+WAVES) ;;   # the UVM testbench dumps only with +WAVES
        debug) vflags+=(-DDEBUG_PRINT) ;;   # compile the RTL debug prints in
        bnn|bnn_*)
               p=$(bnn_preset "$a")
               [ -z "$p" ] && { echo "unknown BNN configuration: $a"; exit 1; }
               # shellcheck disable=SC2206  # the preset is a list of options
               vflags+=($p); obj_suffix="_${a}"
               [ "${mode}" = uvm ] && vflags+=(-GNpuBnn=1) ;;
        -G*)   vflags+=("$a") ;;            # parameter of the top module
        +*)    plusargs+=("$a") ;;
    esac
done

# own build folder for the BNN build, so that stub and BNN builds coexist
obj_dir="obj_dir_${mode}${obj_suffix}"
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
