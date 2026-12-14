# =============================================================================
# Place & route, stage 9: extraction and final timing / power (OpenROAD)
#
# Called by run.sh (./run.sh final: typ, fast and slow, one run each).
# Standalone:
#   PNR_CORNER=slow openroad -no_splash -exit asic/ihp130/scripts/or_final.tcl
#
# Input:  build/pnr/8_drt.odb
# Output: build/pnr/9_final.spef (extracted parasitics), build/pnr/9_final.v
#         (final netlist), reports in build/pnr/reports/9_final/<corner>/
#
# Until now every wire was estimated (length from the cell positions or the
# global routes, average R and C per um). Now the wires exist: extraction
# (OpenRCX) computes the resistance and capacitance of every wire piece from
# its real geometry: width, length, layer, and the distance to its neighbours
# (coupling capacitance), with the extraction rules of the technology. The
# result is a SPEF file (Standard Parasitic Exchange Format), the standard
# input for sign-off STA. Then timing, design rules and power are reported
# with these values, at one corner per run. Like ORFS 6_report.
#
# This stage only reports, it changes nothing in the layout.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Extraction and final timing (OpenRCX, OpenSTA) at corner $pnr_corner"
puts "========================================================"

load_checkpoint 8_drt
use_real_clocks

set dir "$pnr_dir/reports/9_final/$pnr_corner"
file mkdir $dir

# -----------------------------------------------------------------------------
# Step 1: extraction
#   The rules (IHP_rcx_patterns.rules, from ORFS) contain one process corner
#   (index 0); the liberty files of the corner are loaded by or_setup.tcl.
#   extract_parasitics: R and C of every routed net (log: number of nets,
#   resistor segments, capacitors, coupling capacitors)
#   write_spef / read_spef: store the result and hand it to STA
# -----------------------------------------------------------------------------

define_process_corner -ext_model_index 0 X
extract_parasitics -ext_model_file $rcx_rules
write_spef "$pnr_dir/9_final.spef"
read_spef  "$pnr_dir/9_final.spef"

# -----------------------------------------------------------------------------
# Step 2: timing with the extracted parasitics
#   summary.rpt: worst slack, total negative slack, violating endpoints
#                (setup and hold), slew / capacitance violations, max.
#                frequency (sta::max_fanout_violation_count crashes in this
#                OpenROAD version: fanout violations only in drv_violations.rpt)
#   setup_paths.rpt / hold_paths.rpt: worst paths per clock
#   drv_violations.rpt: max slew / capacitance / fanout violations
# -----------------------------------------------------------------------------

set f [open "$dir/summary.rpt" w]
puts $f "Stage 9_final, corner $pnr_corner ($stdcell_corner), extracted parasitics"
puts $f [format "worst slack setup:         %10.3f ns" [sta::worst_slack -max]]
puts $f [format "worst slack hold:          %10.3f ns" [sta::worst_slack -min]]
puts $f [format "tns setup:                 %10.3f ns" [sta::total_negative_slack -max]]
puts $f [format "tns hold:                  %10.3f ns" [sta::total_negative_slack -min]]
puts $f [format "violating endpoints setup: %10d"    [sta::endpoint_violation_count max]]
puts $f [format "violating endpoints hold:  %10d"    [sta::endpoint_violation_count min]]
puts $f [format "max slew violations:       %10d"    [sta::max_slew_violation_count]]
puts $f [format "max cap violations:        %10d"    [sta::max_capacitance_violation_count]]
close $f
report_clock_min_period >> "$dir/summary.rpt"

report_checks -path_delay max -group_path_count 3 -format full_clock_expanded \
   -fields {fanout cap slew} -digits 3 > "$dir/setup_paths.rpt"
report_checks -path_delay min -group_path_count 3 -format full_clock_expanded \
   -fields {fanout cap slew} -digits 3 > "$dir/hold_paths.rpt"
report_check_types -max_slew -max_capacitance -max_fanout -violators \
   > "$dir/drv_violations.rpt"

# -----------------------------------------------------------------------------
# Step 3: power with the extracted wire capacitances (default switching
# activities, no simulation data: still an estimate)
# -----------------------------------------------------------------------------

report_power -digits 4 > "$dir/power.rpt"

# -----------------------------------------------------------------------------
# Step 4 (typical corner only): IR drop with this power, final netlist
#   9_final.v: the netlist of the finished layout (with buffers, diodes,
#   fillers), input for LVS and gate-level simulation
# -----------------------------------------------------------------------------

if {$pnr_corner eq "typ"} {
   # Same as in the placement stage (log: worst-case and average drop)
   foreach net {VDD VSS} {
      set_pdnsim_net_voltage -net $net -voltage [expr {$net eq "VDD" ? 1.2 : 0.0}]
      analyze_power_grid -net $net -voltage_file "$dir/ir_$net.csv"
   }
   write_verilog "$pnr_dir/9_final.v"
}

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

puts ""
set f [open "$dir/summary.rpt"]; puts -nonewline [read $f]; close $f
set f [open "$dir/power.rpt"];   puts -nonewline [read $f]; close $f
