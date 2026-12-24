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
#   3. position of the big blocks (the SRAM macros)
# Standard cells are placed later (stage place). Power grid and pins follow
# in their own stages.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

# Chip size in um (square die). The core is the inner area for cells;
# the margin around it stays free for the power ring and the pins / pads.
#   without pads: die 1800 um, margin 30 um (power ring, pins)
#   with pads:    from the die edge inwards: 70 um free for the seal ring
#                 (added in stage gds), 70 um bond pads, 180 um pad ring,
#                 50 um between pads and core (power ring, wires from the
#                 pads): margin 370 um, die 2480 um. The core keeps the size
#                 of the core-only flow (1740 um).
if {$pads} {
   set die_size    [env_or DIE_SIZE    2480]
   set core_margin [env_or CORE_MARGIN 370]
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
#   Macros are placed by hand here: they are few, so a deliberate position is
#   easy and easy to explain. Both macro types have all signal pins (Metal2)
#   on their bottom edge; the pins must face standard cells.
#   - main SRAMs (RM_IHPSG13_1P_1024x64, 784 x 336 um, 2x, 3x with BnnSplit)
#     and BNN buffer macros (RM_IHPSG13_1P_256x64, 784 x 119 um): at the top
#     edge of the core, side by side, orientation R0 (pins at the bottom,
#     facing the core below). If a macro does not fit into the row any more,
#     a new row ("shelf") starts below, with a channel for the pins of the
#     row above. Large macros first.
#   - DMA FIFO macros (RM_IHPSG13_2P_64x32, 703 x 75 um, 6x = 3 FIFOs with 2
#     macros each): a band at the bottom of the core, one FIFO per row:
#
#        core (standard cells)
#        row 3  MX   data sampler FIFO, pins on top, facing the core above
#        row 2  R0   NPU write FIFO, back to back with row 3, pins at the bottom
#        channel     standard cells between row 1 and row 2
#        row 1  MX   NPU read FIFO, pins on top, facing the channel
#        core edge
#
#     With BnnSplit (second NPU read DMA) there are four rows: rows 3 and 4
#     form a second pair with a channel (odd rows MX, even rows R0).
#
#     MX = mirrored at the x axis (upside down), so the pins are on top.
#     The two NPU FIFOs share the channel: their DMA logic belongs together
#     (both connect to the NPU), so the placer puts it into the channel.
#     Logic placed on the wrong side of a macro row needs a detour around it,
#     which the placer and repair_design do not see (they estimate wires as
#     straight lines): long wires and slow edges at the macro pins.
# -----------------------------------------------------------------------------

# --- 4a: find the macros ----------------------------------------------------
# OpenROAD keeps the design in a database (OpenDB). Tcl talks to it through
# objects with methods, written as [$object method].
#   ord::get_db_block   the "block" = our design in the database
#   $block getInsts     all instances (standard cells and macros)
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

# Split by macro type (library cell name)
set main_macros {}
set fifo_macros {}
foreach name $macro_names {
   set m [[[$block findInst $name] getMaster] getName]
   if {[string match RM_IHPSG13_2P_* $m]} {
      lappend fifo_macros $name
   } else {
      lappend main_macros $name
   }
}

# --- 4b: read back the core position -----------------------------------------
# The database stores coordinates as integers in database units (DBU):
# here 1000 DBU = 1 um (tech LEF: DATABASE MICRONS 1000). Divide to get um.
# The core origin was snapped by initialize_floorplan (e.g. 30 -> 30.24 um),
# so we read the real values instead of using CORE_MARGIN. The numbers in
# the comments below are for PADS=0 (with pads the core starts at 370.4 um).
set dbu      [$block getDbUnitsPerMicron]          ;# 1000
set core     [$block getCoreArea]                  ;# rectangle of the core
set core_x   [expr {[$core xMin] / double($dbu)}]  ;# left edge   (30.24 um)
set core_y   [expr {[$core yMin] / double($dbu)}]  ;# bottom edge (30.24 um)
set core_top [expr {[$core yMax] / double($dbu)}]  ;# top edge  (1769.04 um)
set core_right [expr {[$core xMax] / double($dbu)}] ;# right edge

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

# --- 4d: main SRAMs, left to right at the top --------------------------------
# Distance to the core edge = the halo width below (10 um): the keep-out ring
# then reaches exactly to the core edge. With a larger distance, narrow strips
# of rows would remain between macro and core edge, too narrow for a power
# stripe (the power grid stage fails there: PDN-0179).
set macro_edge 10   ;# distance to the core edge (um)
set macro_gap  60   ;# horizontal space between the macros, for wires (um)

set shelf_channel 100  ;# um between two shelves: pins of the upper shelf

# Large macros first (by height), then by name
set main_sorted [lsort -command {apply {{a b} {
   set blk [ord::get_db_block]
   set ha [[[$blk findInst $a] getMaster] getHeight]
   set hb [[[$blk findInst $b] getMaster] getHeight]
   if {$ha != $hb} { return [expr {$hb - $ha}] }
   return [string compare $a $b]
}}} $main_macros]

set x [expr {$core_x + $macro_edge}]   ;# wanted left edge of the first macro
set shelf_top [expr {$core_top - $macro_edge}]   ;# top of the current shelf
set shelf_h 0                                     ;# height of the current shelf
foreach name $main_sorted {
   set inst   [$block findInst $name]
   set master [$inst getMaster]
   # Macro size from its LEF (784.48 x 336.46 um), converted from DBU to um
   set w [expr {[$master getWidth]  / double($dbu)}]
   set h [expr {[$master getHeight] / double($dbu)}]

   # Does not fit into this shelf any more: new shelf below
   if {$x + $w > $core_right - $macro_edge && $shelf_h > 0} {
      set shelf_top [expr {$shelf_top - $shelf_h - $shelf_channel}]
      set shelf_h 0
      set x [expr {$core_x + $macro_edge}]
   }
   if {$h > $shelf_h} { set shelf_h $h }

   # Lower left corner: x as wanted, y so that the top of the macro is at
   # the top of the shelf (first shelf: macro_edge below the top of the
   # core); both snapped to the grid
   set px [snap $x                           $core_x $site_w]
   set py [snap [expr {$shelf_top - $h}]     $core_y $row_h]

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

# --- 4d2: DMA FIFO macros, band at the bottom ---------------------------------
# Sorted by name, two macros (bits 31:0 and 63:32) per FIFO follow each other:
# one FIFO per row, the two macros side by side. Row order: NPU FIFOs first
# (rows 1 and 2, sharing the channel), the data sampler FIFO last (row 3).
# The band is right-aligned (10 um from the right core edge); the free column
# on the left side connects the logic above and below the band.
#   fifo_channel  height of the standard cell channel between row 1 and row 2
#                 (both rows have their pins there)
#   back to back  rows 2 and 3 have no pins on the facing edges: only the two
#                 halos (2 x 10 um) between them
set fifo_channel 100   ;# um
set fifo_gap     100   ;# um, between the two macros of a row: a corridor
                       ;# for wires from one side of the band to the other
set npu_rows {}
set other_rows {}
foreach {a b} $fifo_macros {
   if {[string match *i_npu_top* $a]} {
      lappend npu_rows [list $a $b]
   } else {
      lappend other_rows [list $a $b]
   }
}
set fifo_rows [concat $npu_rows $other_rows]

set y [expr {$core_y + $macro_edge}]   ;# wanted bottom edge of row 1
set row 0
foreach pair $fifo_rows {
   incr row
   set orient [expr {$row % 2 == 0 ? "R0" : "MX"}]
   # Left edge of the first macro, so that the second one ends macro_edge
   # before the right core edge (both macros have the same size)
   set m0 [[$block findInst [lindex $pair 0]] getMaster]
   set row_w [expr {2 * [$m0 getWidth] / double($dbu) + $fifo_gap}]
   set x [expr {$core_right - $macro_edge - $row_w}]
   foreach name $pair {
      if {$name eq ""} { continue }
      set inst   [$block findInst $name]
      set master [$inst getMaster]
      set w [expr {[$master getWidth]  / double($dbu)}]
      set h [expr {[$master getHeight] / double($dbu)}]
      set px [snap $x $core_x $site_w]
      set py [snap $y $core_y $row_h]
      place_macro -macro_name $name -location [list $px $py] -orientation $orient
      puts [format "  %-45s %s  at (%.2f, %.2f) %s, %.2f x %.2f um" \
               $name [$master getName] $px $py $orient $w $h]
      set x [expr {$px + $w + $fifo_gap}]
   }
   # Next row: after an odd row the channel, after an even row only the
   # two halos (back to back)
   set gap [expr {$row % 2 == 1 ? $fifo_channel : 2 * $macro_edge}]
   set y [expr {$py + $h + $gap}]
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
