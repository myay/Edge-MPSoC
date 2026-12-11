# =============================================================================
# Place & route, stage 6: clock tree synthesis (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_cts.tcl
#
# Input:  build/pnr/5_repair.odb
# Output: build/pnr/6_cts.odb + reports in build/pnr/reports/6_cts/
#
# Until now the clocks were ideal: the edge reaches all ~13,000 flip-flops at
# the same moment. Physically, clk_i is one net from one pin to thousands of
# clock pins all over the die. CTS builds a tree of clock buffers from the
# pin to every flip-flop, with
#   low skew:   the clock arrives everywhere at nearly the same time
#   good slew:  sharp clock edges at every flip-flop
# Latency (delay from the pin to the flip-flops) may be large, as long as it
# is the same everywhere.
# After CTS, STA uses the real clock (propagated clock): hold timing becomes
# meaningful, and repair_timing fixes the remaining setup and hold paths.
# Like ORFS 4_1_cts.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Clock tree synthesis (OpenROAD TritonCTS)"
puts "========================================================"

load_checkpoint 5_repair
estimate_wires

set dir "$pnr_dir/reports/6_cts"
file mkdir $dir

# -----------------------------------------------------------------------------
# Step 1: build the clock trees
#   One tree per clock net. The IHP library has no special clock buffers, so
#   the normal buffers are used (buf_2 ... buf_8).
#   -sink_clustering_enable: first group nearby flip-flops into clusters,
#   each driven by one buffer, then connect the clusters in a balanced tree.
#   SPI clock: the tree is built behind the fixed clock inverter / mux cells
#   (cells/pulp_clock_*.sv), which CTS keeps.
# -----------------------------------------------------------------------------

clock_tree_synthesis -buf_list {sg13g2_buf_2 sg13g2_buf_4 sg13g2_buf_8} \
   -root_buf sg13g2_buf_8 -sink_clustering_enable

# -----------------------------------------------------------------------------
# Step 2: use the real clock in STA
#   use_real_clocks (or_setup.tcl): from now on, STA computes the clock
#   arrival at every flip-flop through the tree, instead of assuming an ideal
#   clock, and the clock uncertainty is reduced from 0.25 ns (jitter +
#   expected skew) to 0.1 ns (jitter + margin): the real skew is now known.
#   repair_clock_nets: buffers on clock wires that are too long (e.g. from the
#   clock pin at the die edge to the root of the tree).
# -----------------------------------------------------------------------------

use_real_clocks
estimate_wires
repair_clock_nets

# The new clock buffers are placed roughly: legalize them
detailed_placement
estimate_wires

report_cts -out_file "$dir/cts.rpt"
report_clock_skew   -digits 3 >  "$dir/clock_skew.rpt"
report_clock_latency -digits 3 > "$dir/clock_latency.rpt"
report_timing_stage 6_cts_before "after CTS, before repair_timing"

# -----------------------------------------------------------------------------
# Step 3: repair_timing
#   setup: make slow paths faster (stronger cells, buffering, ...)
#   hold:  make too fast paths slower (insert delay cells)
#   Hold is fixed first with a small margin, then setup is repaired without
#   breaking hold. Both work on the real clock now.
# -----------------------------------------------------------------------------

repair_timing -setup -hold -hold_margin 0.05

# Legalize the changed and new cells, then the final timing of this stage
detailed_placement
optimize_mirroring
check_placement -verbose
estimate_wires

report_clock_skew -digits 3 > "$dir/clock_skew_final.rpt"
report_timing_stage 6_cts "after CTS and repair_timing"

# -----------------------------------------------------------------------------
# Step 4: power for the new cells (clock buffers, delay cells), see repair
# -----------------------------------------------------------------------------

global_connect

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 6_cts
puts ""
report_stage    6_cts
