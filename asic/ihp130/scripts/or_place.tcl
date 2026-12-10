# =============================================================================
# Place & route, stage 4: placement (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_place.tcl
#
# Input:  build/pnr/3_pins.odb
# Output: build/pnr/4_place.odb + reports in build/pnr/reports/4_place/
#
# Every standard cell gets its final position. Two steps, like ORFS
# (3_3_place_gp and 3_5_place_dp):
#   global placement:   where roughly? Spread the cells over the core,
#                       connected cells close together, now with the pins
#   detailed placement: exactly where? Move every cell to a legal position:
#                       inside a row, on a site, no overlaps
# Then two checks with the cell positions known:
#   timing with estimated wires (compare with the pre-layout STA)
#   IR drop: voltage drop in the power grid (was the grid strong enough?)
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Placement (OpenROAD global + detailed placement)"
puts "========================================================"

load_checkpoint 3_pins

set dir "$pnr_dir/reports/4_place"
file mkdir $dir

# -----------------------------------------------------------------------------
# Step 1: global placement
#   Same algorithm as the helper placement in the pins stage, but now the
#   pins are fixed and pull their logic towards the edge.
#   Iterations: wires pull connected cells together, density pushes crowded
#   cells apart, until the overflow is below 10 %.
#   Target density 0.7 (default): in every small area, at most 70 % is
#   filled with cells; the rest stays free for wires and for buffers that
#   are added later (repair, CTS).
# -----------------------------------------------------------------------------

global_placement

# -----------------------------------------------------------------------------
# Step 2: detailed placement
#   Global placement leaves small overlaps, and cells are not yet on the
#   grid. detailed_placement moves every cell (as little as possible) to a
#   legal position: inside a row, on a site, no overlaps, in the row's
#   orientation. Now the cells' VDD/VSS pins lie on the rails (abutment).
#   optimize_mirroring: mirror cells left/right where it shortens wires.
# -----------------------------------------------------------------------------

detailed_placement
optimize_mirroring

# check_placement: every cell legal? (stops with an error otherwise)
check_placement -verbose

# -----------------------------------------------------------------------------
# Step 3: timing with estimated wires
#   Before placement, STA had no wires (only cell delays and pin loads).
#   Now the distance between connected cells is known: estimate_parasitics
#   estimates every wire (length from the placement, resistance and
#   capacitance per um of a typical routing layer from the tech LEF).
#   Signals: Metal3, clock: Metal5 (clock nets are routed on higher layers).
# -----------------------------------------------------------------------------

set_wire_rc -signal -layer Metal3
set_wire_rc -clock  -layer Metal5
estimate_parasitics -placement

set f [open "$dir/timing.rpt" w]
puts $f "Timing after placement (typical corner, estimated wires)"
puts $f [format "worst slack max (setup): %8.3f ns" [sta::worst_slack -max]]
puts $f [format "worst slack min (hold):  %8.3f ns" [sta::worst_slack -min]]
puts $f [format "tns max:                 %8.3f ns" [sta::total_negative_slack -max]]
close $f
report_checks -path_delay max -group_path_count 3 -format full_clock_expanded \
   -fields {fanout cap slew} -digits 3 > "$dir/setup_paths.rpt"
report_check_types -max_slew -max_capacitance -max_fanout -violators \
   > "$dir/drv_violations.rpt"

# -----------------------------------------------------------------------------
# Step 4: IR drop (voltage drop in the power grid)
#   Now every cell has a position and (from STA) an estimated power.
#   analyze_power_grid computes the voltage at every node of the grid:
#   a big resistor network (stripes, vias, rails) with current sources at
#   the cells and the supply at the pins (ring and stripes, -pins in pdn).
# -----------------------------------------------------------------------------

foreach net {VDD VSS} {
   set_pdnsim_net_voltage -net $net -voltage [expr {$net eq "VDD" ? 1.2 : 0.0}]
   analyze_power_grid -net $net -voltage_file "$dir/ir_$net.csv"
}

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 4_place
puts ""
set f [open "$dir/timing.rpt"]; puts -nonewline [read $f]; close $f
report_stage    4_place
