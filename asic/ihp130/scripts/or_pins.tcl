# =============================================================================
# Place & route, stage 3: I/O pins (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_pins.tcl
#
# Input:  build/pnr/2_pdn.odb
# Output: build/pnr/3_pins.odb + reports in build/pnr/reports/3_pins/
#
# Places the 16 signal ports of the SoC (clock, reset, SPI, ...) on the die
# edge. A pin is a small metal shape at the edge where a signal enters or
# leaves the design (later: where the wire to the pad ring connects).
#
# Chicken-and-egg problem: good pin positions need the positions of the
# connected cells, and placement needs the pin positions. We solve it like
# OpenROAD-flow-scripts (ORFS, stages 3_1 and 3_2):
#   1. a rough global placement that ignores the pins (-skip_io): now we
#      know roughly where the logic of each port ends up
#   2. place_pins: each pin on the edge close to its cells (short wires)
# The placement stage then places all cells again, now with the final pins.
#
# With pads (PADS=1, the default) this stage does nothing: the ports sit on
# their pad cells, placed in the floorplan stage.
#
# So this stage contains a placement, but only as a helper: its cell
# positions are a rough guess, used to decide where the pins go. The
# iterations in the log (Overflow, HPWL) come from this global placement.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " I/O pins (OpenROAD place_pins)"
puts "========================================================"

load_checkpoint 2_pdn

# With pads (PADS=1) the ports are already placed: every port sits on the
# bond area of its pad cell (floorplan stage, or_padring.tcl). The pads were
# placed by hand (or_padring.tcl), so there is nothing to do here; the
# checkpoint is passed on unchanged.
if {$pads} {
   puts "Pads: the ports are on their pad cells (floorplan stage), no pins to place."
   save_checkpoint 3_pins
   puts ""
   report_stage    3_pins
   exit
}

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]

# -----------------------------------------------------------------------------
# Step 1: keep the die edge free next to the macros
#   The macros block Metal1-4 (LEF: OBS). A macro that sits next to a core
#   edge (main SRAMs: top edge; FIFO macros: bottom and right edge) leaves no
#   room for a pin wire on that edge, so we exclude the edge along the macro,
#   plus the halo on both sides. Macros inside the core block nothing at the
#   edge.
#   -exclude <edge>:<from>-<to>  (um, along the edge)
# -----------------------------------------------------------------------------

set halo 10
set core [$block getCoreArea]
set near [expr {2 * $halo * $dbu}]   ;# "next to the edge": closer than 2 halos
set excludes {}
foreach inst [$block getInsts] {
   if {![[$inst getMaster] isBlock]} { continue }
   set box [$inst getBBox]
   set x0 [expr {[$box xMin] / double($dbu) - $halo}]
   set x1 [expr {[$box xMax] / double($dbu) + $halo}]
   set y0 [expr {[$box yMin] / double($dbu) - $halo}]
   set y1 [expr {[$box yMax] / double($dbu) + $halo}]
   set edges {}
   if {[$core yMax] - [$box yMax] < $near} { lappend edges [format "top:%.2f-%.2f"    $x0 $x1] }
   if {[$box yMin] - [$core yMin] < $near} { lappend edges [format "bottom:%.2f-%.2f" $x0 $x1] }
   if {[$box xMin] - [$core xMin] < $near} { lappend edges [format "left:%.2f-%.2f"   $y0 $y1] }
   if {[$core xMax] - [$box xMax] < $near} { lappend edges [format "right:%.2f-%.2f"  $y0 $y1] }
   foreach e $edges {
      lappend excludes -exclude $e
      puts "No pins on $e um ([$inst getName])"
   }
}

# -----------------------------------------------------------------------------
# Step 2: rough placement without pins
#   global_placement spreads the cells over the core so that connected cells
#   are close together. -skip_io: ignore the (not yet placed) pins.
#   Only a first guess: the cells overlap and are not on legal sites yet.
# -----------------------------------------------------------------------------

global_placement -skip_io

# -----------------------------------------------------------------------------
# Step 3: place the pins
#   place_pins puts every pin on the edge, as close as possible to the cells
#   it connects to (sum of wire lengths minimal).
#   Layers follow the preferred direction (tech LEF):
#     left/right edge: the wire leaves horizontally -> Metal3 (horizontal)
#     top/bottom edge: the wire leaves vertically   -> Metal2 (vertical)
#   Pins are put on routing tracks of these layers.
# -----------------------------------------------------------------------------

place_pins -hor_layers Metal3 -ver_layers Metal2 {*}$excludes

# -----------------------------------------------------------------------------
# Step 4: report: one line per pin (name, edge, layer, position)
# -----------------------------------------------------------------------------

set dir "$pnr_dir/reports/3_pins"
file mkdir $dir
set die [$block getDieArea]

set f [open "$dir/pins.rpt" w]
puts $f [format "%-16s %-7s %-7s %10s %10s" Pin Edge Layer x(um) y(um)]
foreach bterm [lsort -command {apply {{a b} {string compare [$a getName] [$b getName]}}} [$block getBTerms]] {
   # Power pins (VDD, VSS) come from the pdn stage; only signal pins here
   if {[[$bterm getNet] isSpecial]} continue
   foreach bpin [$bterm getBPins] {
      foreach box [$bpin getBoxes] {
         set x [expr {([$box xMin] + [$box xMax]) / 2.0 / $dbu}]
         set y [expr {([$box yMin] + [$box yMax]) / 2.0 / $dbu}]
         if     {[$box xMin] <= [$die xMin]} { set edge left
         } elseif {[$box xMax] >= [$die xMax]} { set edge right
         } elseif {[$box yMin] <= [$die yMin]} { set edge bottom
         } else                              { set edge top }
         puts $f [format "%-16s %-7s %-7s %10.2f %10.2f" \
                     [string map {\\ ""} [$bterm getName]] $edge [[$box getTechLayer] getName] $x $y]
      }
   }
}
close $f
set f [open "$dir/pins.rpt"]; puts -nonewline [read $f]; close $f

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 3_pins
puts ""
report_stage    3_pins
