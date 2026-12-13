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
# the margin around it stays free for the power ring and the pins / pads.
#   without pads: die 1800 um, margin 30 um (power ring, pins)
#   with pads:    the pad ring needs 180 um on every side, plus 50 um
#                 between pads and core (power ring, wires from the pads):
#                 margin 230 um, die 2200 um. The core keeps the same size.
if {$pads} {
   set die_size    [env_or DIE_SIZE    2200]
   set core_margin [env_or CORE_MARGIN 230]
} else {
   set die_size    [env_or DIE_SIZE    1800]
   set core_margin [env_or CORE_MARGIN 30]
}

puts "========================================================"
puts " Floorplan (OpenROAD)"
puts "   Netlist:    $netlist"
puts "   Top:        $pnr_top"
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
# Step 3b: pad ring (only with pads): scripts/or_padring.tcl
# -----------------------------------------------------------------------------

if {$pads} {
   source [file join [file dirname [info script]] or_padring.tcl]
}

# -----------------------------------------------------------------------------
# Step 4: place the SRAM macros
#   Macros are placed by hand here: they are big (784 x 336 um each) and few,
#   so a deliberate position is easy and easy to explain.
#   - both at the top edge of the core, side by side
#   - orientation R0: the signal pins (Metal2) are on the bottom edge of the
#     macro and thus face the standard cells in the core below
# -----------------------------------------------------------------------------

# --- 4a: find the macros ----------------------------------------------------
# OpenROAD keeps the design in a database (OpenDB). Tcl talks to it through
# objects with methods, written as [$object method].
#   ord::get_db_block   the "block" = our design in the database
#   $block getInsts     all instances (59,824 cells and macros)
#   $inst getMaster     the library cell of an instance (e.g. sg13g2_nand2_1)
#   $master isBlock     1 for a macro (LEF: CLASS BLOCK), 0 for a standard cell
set block [ord::get_db_block]
set macro_names {}
foreach inst [$block getInsts] {
   if {[[$inst getMaster] isBlock]} {
      lappend macro_names [$inst getName]     ;# remember the instance name
   }
}
# Sort by name, so the macros are always placed in the same order
set macro_names [lsort $macro_names]
puts "Macros found: [llength $macro_names]"

# --- 4b: read back the core position -----------------------------------------
# The database stores coordinates as integers in database units (DBU):
# here 1000 DBU = 1 um (tech LEF: DATABASE MICRONS 1000). Divide to get um.
# The core origin was snapped by initialize_floorplan (30 -> 30.24 um),
# so we read the real values instead of using CORE_MARGIN.
set dbu      [$block getDbUnitsPerMicron]          ;# 1000
set core     [$block getCoreArea]                  ;# rectangle of the core
set core_x   [expr {[$core xMin] / double($dbu)}]  ;# left edge   (30.24 um)
set core_y   [expr {[$core yMin] / double($dbu)}]  ;# bottom edge (30.24 um)
set core_top [expr {[$core yMax] / double($dbu)}]  ;# top edge  (1769.04 um)

# --- 4c: grid ----------------------------------------------------------------
# A macro must sit on the grid of the rows: x on a multiple of the site width,
# y on a multiple of the row height, both counted from the core origin.
set site_w 0.48   ;# site width  (um)
set row_h  3.78   ;# row height  (um)

# snap: round a coordinate to the nearest grid point
#   value  the wanted coordinate, origin  where the grid starts, step  grid size
#   e.g. snap 50.0 30.24 0.48 -> 30.24 + round(19.76 / 0.48) * 0.48 = 50.40
proc snap {value origin step} {
   expr {$origin + round(($value - $origin) / $step) * $step}
}

# --- 4d: place the macros, left to right -------------------------------------
# Distance to the core edge = the halo width below (10 um): the keep-out ring
# then reaches exactly to the core edge. With a larger distance, narrow strips
# of rows would remain between macro and core edge, too narrow for a power
# stripe (the power grid stage fails there: PDN-0179).
set macro_edge 10   ;# distance to the core edge (um)
set macro_gap  60   ;# horizontal space between the macros, for wires (um)

set x [expr {$core_x + $macro_edge}]   ;# wanted left edge of the first macro
foreach name $macro_names {
   set inst   [$block findInst $name]
   set master [$inst getMaster]
   # Macro size from its LEF (784.48 x 336.46 um), converted from DBU to um
   set w [expr {[$master getWidth]  / double($dbu)}]
   set h [expr {[$master getHeight] / double($dbu)}]

   # Lower left corner: x as wanted, y so that the top of the macro is
   # macro_edge below the top of the core; both snapped to the grid
   set px [snap $x                                   $core_x $site_w]
   set py [snap [expr {$core_top - $macro_edge - $h}] $core_y $row_h]

   # Place the macro and lock it there (status LOCKED: placement will not
   # move it).
   # Orientation R0 = not rotated or mirrored: the signal pins stay on the
   # bottom edge, facing the standard cells below.
   # place_macro shifts the macro slightly so that some of its pins line up
   # with the routing tracks (warning MPL-0002 is expected: the SRAM pin
   # spacing does not match the track pitch, the router handles that)
   place_macro -macro_name $name -location [list $px $py] -orientation R0

   puts [format "  %-45s %s  at (%.2f, %.2f), %.2f x %.2f um" \
            $name [$master getName] $px $py $w $h]

   # The next macro starts after this one plus the gap
   set x [expr {$px + $w + $macro_gap}]
}

# --- 4e: keep the standard cells away from the macros -------------------------
# The rows still run under the macros. cut_rows removes the row pieces that
# overlap a macro, plus a 10 um keep-out ring around it (halo): space for the
# wires to the macro pins and the macro power connections.
cut_rows -halo_width_x 10 -halo_width_y 10

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

# Write the database to build/pnr/1_floorplan.odb (input for the next stage).
# save_checkpoint and report_stage are defined in or_setup.tcl.
save_checkpoint 1_floorplan

# Area report (printed and written to build/pnr/reports/1_floorplan/area.rpt)
# and layout image (layout.png)
puts ""
report_stage    1_floorplan
