# =============================================================================
# Place & route, stage 5: repair design (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_repair.tcl
#
# Input:  build/pnr/4_place.odb
# Output: build/pnr/5_repair.odb + reports in build/pnr/reports/5_repair/
#
# After placement, timing is far off: some outputs drive hundreds of loads
# spread over the die (e.g. a flip-flop with fanout 1101). Every cell output
# has electrical limits from the liberty file:
#   max capacitance   how much load (wires + input pins) it may drive
#   max slew          how slow its edges may become
#   max fanout        how many inputs it may drive (if set)
# repair_design fixes these violations (like ORFS 3_4_place_resized):
#   buffering:  split a big net into a tree of buffers, so every driver only
#               drives a few loads
#   resizing:   replace a weak cell (_1) by a stronger one (_2, _4, ...)
# Fixing setup and hold path by path (repair_timing) follows after CTS, when
# the clock tree is real.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Repair design (OpenROAD repair_design)"
puts "========================================================"

load_checkpoint 4_place

# -----------------------------------------------------------------------------
# Step 1: timing before repair (same as at the end of the place stage)
#   repair_design needs the wire estimates: a long wire is a big load.
# -----------------------------------------------------------------------------

estimate_wires
report_timing_stage 5_repair_before "before repair, estimated wires"

# -----------------------------------------------------------------------------
# Step 2: prepare two kinds of nets that repair_design does not touch
#   a) Nets driven directly by an input port (e.g. rst_ni -> 9612 flip-flop
#      resets). buffer_ports puts a buffer behind every input port and in
#      front of every output port; then repair_design can build a buffer
#      tree behind it. (ORFS does the same.)
#   b) Constants. Synthesis created only one tie-high and one tie-low cell
#      for the whole chip; each drives every constant input (e.g. the unused
#      SRAM BIST pins of both SRAMs). repair_tie_fanout gives every such
#      input its own tie cell, placed right next to it.
#   c) SRAM macro outputs. A macro output may only drive a small load (max
#      capacitance 0.06 pF), and the wire from a macro to its logic can make
#      a long detour around the macros, which repair_design does not see (it
#      estimates wires as straight lines). So every macro output gets a
#      buffer (sg13g2_buf_4) right in front of the pin, just outside the
#      halo: the macro only drives a few um of wire, the buffer drives the
#      long one. The buffers are dont_touch, so later repair steps do not
#      remove them again.
# -----------------------------------------------------------------------------

buffer_ports
repair_tie_fanout sg13g2_tiehi/L_HI
repair_tie_fanout sg13g2_tielo/L_LO

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set obufs {}
foreach inst [$block getInsts] {
   if {![[$inst getMaster] isBlock]} { continue }        ;# macros only
   set bb   [$inst getBBox]
   set ymid [expr {([$bb yMin] + [$bb yMax]) / 2}]
   foreach it [$inst getITerms] {
      if {[$it getIoType] ne "OUTPUT"} { continue }
      set net [$it getNet]
      if {$net eq "NULL"} { continue }                   ;# unused output
      # Pin position; the buffer goes 15 um away from the macro edge with
      # the pin (halo 10 um), below or above the macro
      lassign [$it getAvgXY] ok x y
      if {$y < $ymid} {
         set by [expr {[$bb yMin] - 15 * $dbu}]
      } else {
         set by [expr {[$bb yMax] + 15 * $dbu}]
      }
      set buf [insert_buffer -buffer_cell sg13g2_buf_4 -net [$net getName] \
                  -location [list [expr {$x / double($dbu)}] [expr {$by / double($dbu)}]] \
                  -buffer_name macro_obuf]
      lappend obufs $buf
   }
}
# Power pins first (global_connect skips dont_touch cells), then dont_touch
global_connect
foreach buf $obufs { set_dont_touch $buf }
puts "Macro output buffers inserted: [llength $obufs]"

# -----------------------------------------------------------------------------
# Step 3: repair_design
#   Goes through all nets and fixes max slew, max capacitance and max fanout
#   violations by inserting buffers and resizing cells. It prints how many
#   buffers were inserted and how many cells were resized.
#   The new buffers are placed roughly (overlapping the existing cells).
#   -slew_margin / -cap_margin 20: repair as if the limits were 20 % tighter.
#   repair_design estimates every wire as a straight Steiner tree; the real
#   routes (global routing) are longer, e.g. around macros. Without a margin,
#   nets just below the limit here end up above it after routing (seen at the
#   SRAM inputs, whose slew limit of 0.48 ns is tight).
# -----------------------------------------------------------------------------

repair_design -slew_margin 20 -cap_margin 20

# -----------------------------------------------------------------------------
# Step 4: legalize again
#   The new buffers need legal positions: detailed placement moves them (and
#   their neighbours, as little as possible) into the rows.
# -----------------------------------------------------------------------------

detailed_placement
optimize_mirroring
check_placement -verbose

# -----------------------------------------------------------------------------
# Step 5: timing after repair
#   New cells, new nets: estimate the wires again, then STA.
# -----------------------------------------------------------------------------

estimate_wires
report_timing_stage 5_repair "after repair_design, estimated wires"

# -----------------------------------------------------------------------------
# Step 6: power for the new cells
#   The new buffers and tie cells have VDD/VSS pins, but they are not on a net
#   yet (only logically; physically they already sit on the rails).
#   global_connect applies the rules from the pdn stage again (they are stored
#   in the checkpoint) and connects them.
# -----------------------------------------------------------------------------

global_connect

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 5_repair
puts ""
report_stage    5_repair
