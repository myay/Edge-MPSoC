# =============================================================================
# Place & route, stage 8: detailed routing and filler cells (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_drt.tcl
#
# Input:  build/pnr/7_grt.odb (with the route guides of global routing)
# Output: build/pnr/8_drt.odb + reports in build/pnr/reports/8_drt/
#
# Global routing only planned the wires (which gcells and layers each net
# uses). Detailed routing (TritonRoute) draws the real wires: on the tracks,
# with vias, following all design rules (width, spacing, via enclosure, ...).
# It works in iterations: the first pass routes everything and leaves design
# rule violations (DRC), the next passes rip up and reroute the wires around
# each violation until (ideally) none are left.
# Afterwards the gaps in the rows are closed with filler cells.
# Like ORFS 5_2_route and 5_3_fillcell.
#
# Timing with the real wires follows in stage 9 (extraction + STA at all
# corners); this stage only reports the routing result.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Detailed routing (OpenROAD TritonRoute) and fillers"
puts "========================================================"

load_checkpoint 7_grt
use_real_clocks

set dir "$pnr_dir/reports/8_drt"
file mkdir $dir

# Detailed routing is the slowest step of the flow, but it runs in parallel:
# THREADS (default: all CPU cores). The other stages run on one thread.
set threads [env_or THREADS [exec nproc]]
set_thread_count $threads
puts "Threads: $threads"

# -----------------------------------------------------------------------------
# Step 1: detailed routing
#   Same layers as global routing (set_routing_layers): Metal2-Metal5
#   (Metal1 only to reach the cell pins, TopMetal1/2 belong to the power grid).
#   The route guides of global routing are stored in the checkpoint.
#   -output_drc: remaining design rule violations (empty if none)
#   -verbose 1:  one log line block per iteration with the number of
#                violations ("Number of violations = ...")
# -----------------------------------------------------------------------------

set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set route_args [list -output_drc "$dir/drc.rpt" -verbose 1]

detailed_route {*}$route_args

# -----------------------------------------------------------------------------
# Step 2: antennas with the real wires
#   After global routing the antennas were checked on the planned wires; now
#   the real wires are known. If violations are left: insert diodes
#   (repair_antennas) and route the changed nets again, a few rounds at most.
# -----------------------------------------------------------------------------

set ant_round 0
while {[check_antennas -report_file "$dir/antenna.rpt"] > 0 && $ant_round < 5} {
   incr ant_round
   puts "Antenna repair, round $ant_round"
   repair_antennas sg13g2_antennanp -iterations 1
   detailed_route {*}$route_args
}
# The loop stops after 5 rounds even if violations are left: say so clearly
set ant_left [check_antennas -report_file "$dir/antenna.rpt"]
if {$ant_left > 0} {
   puts "WARNING: $ant_left antenna violation(s) left after $ant_round repair rounds, see $dir/antenna.rpt"
} else {
   puts "Antennas: no violations ($ant_round repair rounds)"
}

# -----------------------------------------------------------------------------
# Step 3: filler cells
#   The rows still have gaps between the cells. The manufacturing rules need
#   continuous wells (n-well, p-substrate taps) and continuous power rails
#   along every row, so every gap is filled. Larger gaps get decoupling cells
#   (sg13g2_decap_8 / _4: small capacitors between VDD and VSS, a local charge
#   reservoir that smooths the short current peaks at the clock edges);
#   the smallest gaps get plain fillers (sg13g2_fill_2 / _1).
#   Fillers have only power pins, no signal pins: routing is not affected.
# -----------------------------------------------------------------------------

filler_placement {sg13g2_decap_8 sg13g2_decap_4 sg13g2_fill_2 sg13g2_fill_1}
check_placement -verbose
global_connect

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 8_drt
puts ""
report_stage    8_drt
