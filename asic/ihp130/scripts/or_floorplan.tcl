# =============================================================================
# Place & route, stage 1: floorplan (OpenROAD)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_floorplan.tcl
#
# Input:  gate-level netlist from synthesis
# Output: build/pnr/1_floorplan.odb + reports in build/pnr/reports/1_floorplan/
#
# The floorplan decides the "map" of the chip before any cell is placed:
#   1. die and core size
#   2. rows (where standard cells may sit) and routing tracks (where wires may go)
#   3. position of the big blocks (the two SRAM macros)
# Standard cells are placed later (stage place). Power grid and pins follow
# in their own stages.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

# Chip size in um (square die). The core is the inner area for cells;
# the margin around it stays free (later: power ring, pins, pads).
set die_size    [env_or DIE_SIZE    1800]
set core_margin [env_or CORE_MARGIN 30]

puts "========================================================"
puts " Floorplan (OpenROAD)"
puts "   Netlist:    $netlist"
puts "   Die:        $die_size x $die_size um"
puts "   Core:       margin $core_margin um"
puts "========================================================"

# -----------------------------------------------------------------------------
# Step 1: load the design (LEF + liberty + netlist + SDC)
# -----------------------------------------------------------------------------

load_netlist

# -----------------------------------------------------------------------------
# Step 2: die, core and rows
#   die:  the whole chip
#   core: the area inside, filled with rows of CoreSite (3.78 um high)
#   Every standard cell has the height of one row; placement later
#   puts cells only into these rows.
# -----------------------------------------------------------------------------

set core_end [expr {$die_size - $core_margin}]
initialize_floorplan \
   -die_area  [list 0 0 $die_size $die_size] \
   -core_area [list $core_margin $core_margin $core_end $core_end] \
   -site      $site

# -----------------------------------------------------------------------------
# Step 3: routing tracks
#   The router may only draw wires on tracks: a grid per metal layer, with
#   the pitch and direction from the tech LEF (e.g. Metal2: vertical, 0.48 um)
# -----------------------------------------------------------------------------

make_tracks

# -----------------------------------------------------------------------------
# Step 4: place the SRAM macros
#   Macros are placed by hand here: they are big (784 x 336 um each) and few,
#   so a deliberate position is easy and easy to explain.
#   - both at the top edge of the core, side by side
#   - orientation R0: the signal pins (Metal2) are on the bottom edge of the
#     macro and thus face the standard cells in the core below
# -----------------------------------------------------------------------------

# Find the macros: instances whose master is a block (not a standard cell)
set block [ord::get_db_block]
set macros {}
foreach inst [$block getInsts] {
   if {[[$inst getMaster] isBlock]} { lappend macros $inst }
}
set macros [lsort -command {apply {{a b} {string compare [$a getName] [$b getName]}}} $macros]
puts "Macros found: [llength $macros]"

# Positions must lie on the row/site grid of the core. The core origin was
# snapped to this grid by initialize_floorplan (30 -> 30.24 um), so read it back.
set dbu    [$block getDbUnitsPerMicron]
set core   [$block getCoreArea]
set core_x [expr {[$core xMin] / double($dbu)}]
set core_y [expr {[$core yMin] / double($dbu)}]
set core_top [expr {[$core yMax] / double($dbu)}]
set site_w 0.48
set row_h  3.78
proc snap {value origin step} {
   expr {$origin + round(($value - $origin) / $step) * $step}
}

set macro_gap  60   ;# horizontal space between the macros (for routing)
set macro_edge 20   ;# space to the core edge
set x $core_x
foreach inst $macros {
   set master [$inst getMaster]
   set w [expr {[$master getWidth]  / double($dbu)}]   ;# database units -> um
   set h [expr {[$master getHeight] / double($dbu)}]
   set px [snap [expr {$x + $macro_edge}] $core_x $site_w]
   set py [snap [expr {$core_top - $macro_edge - $h}] $core_y $row_h]
   # place_macro shifts the macro slightly so that some of its pins line up
   # with the routing tracks (warning MPL-0002 is expected: the SRAM pin
   # spacing does not match the track pitch, the router handles that)
   place_macro -macro_name [$inst getName] -location [list $px $py] -orientation R0
   puts [format "  %-45s %s  at (%.2f, %.2f), %.2f x %.2f um" \
            [$inst getName] [$master getName] $px $py $w $h]
   set x [expr {$px + $w + $macro_gap - $macro_edge}]
}

# Remove the rows below and around the macros (halo = keep-out ring),
# so no standard cell is placed on or right next to a macro
cut_rows -halo_width_x 10 -halo_width_y 10

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 1_floorplan

# Area report (printed and written to file) and layout image
puts ""
report_stage    1_floorplan
