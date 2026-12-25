# =============================================================================
# Static timing analysis (OpenSTA) for the Edge-MPSoC ASIC flow (IHP SG13G2)
#
# Called by run.sh, once per corner. Standalone:
#   STA_CORNER=slow sta -no_splash -exit asic/ihp130/scripts/sta.tcl
#
# Input:  gate-level netlist from synthesis + liberty files + SDC
# Output: timing reports in build/sta/<corner>/
#
# Before place & route, this is an estimate:
#   - no wires yet: only cell delays and pin capacitances are counted
#   - ideal clocks: no clock tree yet (see uncertainty in the SDC)
#   - no buffering yet: nets with very high fanout (reset, tie cells, enables)
#     show huge slews; place & route inserts buffers there (repair_design)
# =============================================================================

# -----------------------------------------------------------------------------
# Settings (taken from run.sh via env, with defaults for standalone use)
# -----------------------------------------------------------------------------

set script_dir [file dirname [file normalize [info script]]]
set flow_dir   [file normalize "$script_dir/.."]

proc env_or {name default} {
   if {[info exists ::env($name)]} { return $::env($name) }
   return $default
}

set top        [env_or TOP        soc]
set build_dir  [env_or BUILD_DIR  "$flow_dir/build"]
set pdk_root   [env_or PDK_ROOT   /opt/pdks]
set corner     [env_or STA_CORNER typ]

set netlist    "$build_dir/synth/${top}_netlist.v"
set sdc        "$flow_dir/constraints/${top}.sdc"
set report_dir "$build_dir/sta/$corner"
file mkdir $report_dir

# Process corner = voltage + temperature of the liberty files
#   typ:  1.20 V,  25 C   typical silicon (same as synthesis)
#   slow: 1.08 V, 125 C   slow silicon, low voltage, hot: worst case for setup
switch $corner {
   typ  { set stdcell_corner typ_1p20V_25C;  set sram_corner typ_1p20V_25C  }
   slow { set stdcell_corner slow_1p08V_125C; set sram_corner slow_1p08V_125C }
   default { error "Unknown corner: $corner (available: typ slow)" }
}

set libs_ref "$pdk_root/IHP-Open-PDK/ihp-sg13g2/libs.ref"
set libs [list \
   "$libs_ref/sg13g2_stdcell/lib/sg13g2_stdcell_${stdcell_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_1P_1024x64_c2_bm_bist_${sram_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_1P_2048x64_c2_bm_bist_${sram_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_2P_64x32_c2_${sram_corner}.lib" \
]
foreach f [concat $libs [list $netlist $sdc]] {
   if {![file exists $f]} { error "File not found: $f" }
}

puts "========================================================"
puts " Static timing analysis (OpenSTA)"
puts "   Corner:     $corner"
puts "   Netlist:    $netlist"
puts "   SDC:        $sdc"
puts "   Reports:    $report_dir"
puts "========================================================"

# -----------------------------------------------------------------------------
# Step 1: load the design
#   - liberty: delay tables of every cell (standard cells + SRAM macro)
#   - netlist: which cells are connected how
#   - link: connect the netlist cells to their liberty models
#   - SDC: clocks, I/O delays, exceptions (what "on time" means)
# -----------------------------------------------------------------------------

foreach lib $libs { read_liberty $lib }
read_verilog $netlist
link_design $top
read_sdc $sdc

# -----------------------------------------------------------------------------
# Step 2: check the constraints
#   STA only checks what is constrained. check_setup lists what is missing:
#   flip-flops without a clock, unconstrained endpoints, combinational loops, ...
# -----------------------------------------------------------------------------

# Report commands write into a file with "> file" (like a shell)
check_setup -verbose          > "$report_dir/01_check_setup.rpt"
report_clock_properties       > "$report_dir/02_clocks.rpt"

# -----------------------------------------------------------------------------
# Step 3: timing reports
#   setup (max): is the data at the flip-flop before the next clock edge?
#   hold  (min): does the data stay stable long enough after the edge?
#   slack = required time - arrival time; negative slack = violation
#   WNS = worst negative slack, TNS = total negative slack (sum over endpoints)
# -----------------------------------------------------------------------------

# Worst paths per clock group, with slew, capacitance and fanout per stage
report_checks -path_delay max -group_path_count 5 \
   -fields {slew capacitance input_pins fanout} -digits 3 \
   > "$report_dir/03_setup_paths.rpt"
report_checks -path_delay min -group_path_count 5 \
   -fields {slew capacitance input_pins fanout} -digits 3 \
   > "$report_dir/04_hold_paths.rpt"

# Highest clock frequency that the design reaches, per clock
report_clock_min_period       > "$report_dir/05_min_period.rpt"

# Electrical limits from the liberty (max slew / capacitance / fanout).
# Before place & route, violations here are expected on high-fanout nets.
report_check_types -max_slew -max_capacitance -max_fanout -violators \
   > "$report_dir/06_drv_violations.rpt"

# -----------------------------------------------------------------------------
# Summary (console and file)
# -----------------------------------------------------------------------------

# ">" starts a new file, ">>" appends to it
set summary "$report_dir/00_summary.rpt"
report_worst_slack -max -digits 3   >  $summary
report_worst_slack -min -digits 3   >> $summary
report_tns -digits 3                >> $summary
report_clock_min_period             >> $summary

puts ""
puts "Summary ($corner corner):"
set f [open $summary]
puts [read $f]
close $f
