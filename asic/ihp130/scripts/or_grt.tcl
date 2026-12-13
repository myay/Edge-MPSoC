# =============================================================================
# Place & route, stage 7: global routing (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_grt.tcl
#
# Input:  build/pnr/6_cts.odb
# Output: build/pnr/7_grt.odb, build/pnr/7_grt.guide
#         + reports in build/pnr/reports/7_grt/
#
# The plan for the wires: the core is divided into a coarse grid of tiles
# (gcells), and for every net the global router decides which gcells and
# which layers its wire passes through. The exact wires on the tracks follow
# in detailed routing (stage 8), which uses this plan (route guides).
# With the planned wires the timing is much more realistic than with the
# estimates from placement: repair_design and repair_timing run again.
# Then antennas are checked and repaired.
# Like ORFS 5_1_grt.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Global routing (OpenROAD FastRoute)"
puts "========================================================"

load_checkpoint 6_cts
use_real_clocks

set dir "$pnr_dir/reports/7_grt"
file mkdir $dir

# -----------------------------------------------------------------------------
# Step 1: which layers may be used for routing
#   Metal1:     inside the standard cells (pins, internal wiring, rails);
#               the router only uses it to reach the pins
#   Metal2-5:   signal and clock routing (thin, 0.42 / 0.48 um pitch)
#   TopMetal1-2: power grid (ring, stripes), not used for signals
#   Layer adjustment: the global router counts only 90 % of the tracks of
#   every gcell as capacity. The rest is a reserve for detailed routing (pin
#   access, vias, detours around design rule conflicts).
# -----------------------------------------------------------------------------

set_routing_layers -signal Metal2-Metal5 -clock Metal2-Metal5
set_global_routing_layer_adjustment Metal2-Metal5 0.1

# repair_design still needs an average wire resistance / capacitance for the
# wires of buffers it inserts (before they are routed): same as before
set_wire_rc -signal -layer Metal3
set_wire_rc -clock  -layer Metal5

# -----------------------------------------------------------------------------
# Step 2: global routing
#   Every net gets a path through the gcells. Where the demand is higher than
#   the capacity (congestion, overflow), nets are moved around the crowded
#   region in iterations (log: overflow per iteration).
#   congestion.rpt: remaining overflow, per gcell (empty if none)
# -----------------------------------------------------------------------------

global_route -congestion_report_file "$dir/congestion.rpt" -verbose

# -----------------------------------------------------------------------------
# Step 3: timing with the planned wires
#   estimate_parasitics -global_routing: resistance and capacitance from the
#   routed length and the actual layers of every net (tech LEF values per
#   layer), instead of one average layer (set_wire_rc) as before.
# -----------------------------------------------------------------------------

estimate_parasitics -global_routing
report_timing_stage 7_grt_before "after global routing, before repair"

# -----------------------------------------------------------------------------
# Step 4: repair with the planned wires
#   Same commands as in the repair and CTS stages, now with better wire
#   data. Incremental routing: only the nets that change (new buffers,
#   resized cells, moved cells) are routed again.
# -----------------------------------------------------------------------------

global_route -start_incremental
repair_design -slew_margin 20 -cap_margin 20   ;# margins: see or_repair.tcl
repair_timing -setup -hold -hold_margin 0.05
detailed_placement
global_route -end_incremental -congestion_report_file "$dir/congestion_incremental.rpt"

# -----------------------------------------------------------------------------
# Step 5: antennas
#   check_antennas: metal area connected to a gate (per layer) / gate area
#   above the limit from the tech LEF? repair_antennas inserts a diode cell
#   (sg13g2_antennanp) next to every violating gate and reroutes the net.
#   Checked again after detailed routing (real wires).
# -----------------------------------------------------------------------------

repair_antennas sg13g2_antennanp -iterations 5
check_placement -verbose
check_antennas -report_file "$dir/antenna.rpt"

# -----------------------------------------------------------------------------
# Step 6: final timing of this stage, power for the new cells
# -----------------------------------------------------------------------------

estimate_parasitics -global_routing
report_timing_stage 7_grt "after global routing and repair"
global_connect

# -----------------------------------------------------------------------------
# Results
#   7_grt.guide: the route guides (which gcells and layers every net may
#   use), input for detailed routing. Also stored in the checkpoint.
# -----------------------------------------------------------------------------

write_guides "$pnr_dir/7_grt.guide"
save_checkpoint 7_grt
puts ""
report_stage    7_grt
