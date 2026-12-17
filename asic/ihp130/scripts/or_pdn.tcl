# =============================================================================
# Place & route, stage 2: power distribution network (OpenROAD, pdngen)
#
# Called by run.sh. Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_pdn.tcl
#
# Input:  build/pnr/1_floorplan.odb
# Output: build/pnr/2_pdn.odb + reports in build/pnr/reports/2_pdn/
#
# Every cell needs VDD and VSS. Power comes in from outside and travels down
# through the metal stack to the transistors:
#
#   ring around the core     TopMetal1 + TopMetal2 (thick, low resistance)
#     -> stripes             TopMetal1 (vertical) + TopMetal2 (horizontal)
#       -> via stacks        down through Metal5 ... Metal2
#         -> rails           Metal1, along every cell row (the cells touch them)
#   SRAM macros: their power pins are vertical Metal4 stripes; the TopMetal2
#   stripes cross them and connect down to them with via stacks.
#
# The grid is built before placement, so the cells are later placed into rows
# that already have power.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

puts "========================================================"
puts " Power distribution network (OpenROAD pdngen)"
puts "========================================================"

load_checkpoint 1_floorplan

# -----------------------------------------------------------------------------
# Step 1: logical connection of the power pins
#   The netlist from synthesis has no power nets: Yosys only connects signals.
#   global_connect connects every power pin to a net, by pin name:
#     standard cells: VDD, VSS
#     SRAM macro:     VDD!, VSS! (periphery), VDDARRAY! (memory array)
#   VDDARRAY! is supplied with the same 1.2 V as the rest, so it joins VDD.
# -----------------------------------------------------------------------------

add_global_connection -net VDD -pin_pattern {^VDD$}       -power
add_global_connection -net VDD -pin_pattern {^VDD!$}      -power
add_global_connection -net VDD -pin_pattern {^VDDARRAY!$} -power
add_global_connection -net VSS -pin_pattern {^VSS$}       -ground
add_global_connection -net VSS -pin_pattern {^VSS!$}      -ground

# With pads: the pad cells have four supply pins. vdd/vss are the core
# supply (1.2 V), iovdd/iovss the supply of the pad drivers (3.3 V). In the
# pad ring they already form four rings (abutment); here they get their net
# names. IOVDD/IOVSS stay in the pad ring, VDD/VSS also feed the core.
if {$pads} {
   add_global_connection -net VDD   -pin_pattern {^vdd$}   -power
   add_global_connection -net VSS   -pin_pattern {^vss$}   -ground
   add_global_connection -net IOVDD -pin_pattern {^iovdd$} -power
   add_global_connection -net IOVSS -pin_pattern {^iovss$} -ground
}
global_connect

# One voltage domain for the whole core: power net VDD, ground net VSS
set_voltage_domain -name CORE -power VDD -ground VSS

# -----------------------------------------------------------------------------
# Step 2: the core grid (rings, stripes, rails)
#   Widths, pitches and offsets in um. Constraints from the tech LEF:
#     Metal1:    the cell rails are 0.44 um wide, one per row boundary
#     TopMetal1: min. width 1.64 um (vertical)
#     TopMetal2: min. width 2.00 um (horizontal)
#   The stripe pitch (75.6 um = 20 rows) is a trade-off: more stripes give
#   less voltage drop, but take routing space away from signals.
# -----------------------------------------------------------------------------

# -pins (only without pads): the ring and stripes on the top layers become
# the power pins of the design, the place where power enters. Without pins,
# the checks below have no starting point.
# With pads, power enters through the VDD/VSS pads instead (pad ring, see the
# ring below): no pins here.
set grid_pins [expr {$pads ? "" : "-pins {TopMetal1 TopMetal2}"}]
define_pdn_grid -name core -voltage_domains CORE {*}$grid_pins

# Ring around the core, in the free margin between die and core (30 um,
# with pads 370 um):
# two rings (VDD and VSS), each 5 um wide, 2 um apart, 4.5 um from the core
# With pads, the ring is connected to the vdd/vss rails of the pad ring by
# straps (step 4b). Without pads the ring itself is the supply (-pins).
add_pdn_ring -grid core -layers {TopMetal1 TopMetal2} \
   -widths 5.0 -spacings 2.0 -core_offsets 4.5

# Rails: Metal1 along the rows, on top of the VDD/VSS pins of the cells
# (-followpins: follow the row boundaries)
add_pdn_stripe -grid core -layer Metal1 -width 0.44 -followpins

# Stripes across the core, VDD and VSS alternating, connected to the ring
add_pdn_stripe -grid core -layer TopMetal1 -width 2.2 -pitch 75.6 -offset 13.6 \
   -extend_to_core_ring
add_pdn_stripe -grid core -layer TopMetal2 -width 2.2 -pitch 75.6 -offset 13.6 \
   -extend_to_core_ring

# Vias where layers cross:
#   Metal1 rails <-> TopMetal1 stripes: a via stack through Metal2 ... Metal5
#   TopMetal1 <-> TopMetal2: stripes to stripes (and to the ring)
add_pdn_connect -grid core -layers {Metal1 TopMetal1}
add_pdn_connect -grid core -layers {TopMetal1 TopMetal2}

# -----------------------------------------------------------------------------
# Step 3: the SRAM macros
#   A macro grid for every SRAM instance: no new stripes, only via stacks from
#   the TopMetal2 stripes above the macro down to its Metal4 power pins.
# -----------------------------------------------------------------------------

define_pdn_grid -name sram -macro -cells RM_IHPSG13_1P_1024x64_c2_bm_bist \
   -voltage_domains CORE -grid_over_boundary
add_pdn_connect -grid sram -layers {Metal4 TopMetal2}

# DMA FIFO macros (RM_IHPSG13_2P_64x32, 703 x 75 um): too low for the scheme
# above. The TopMetal2 stripes are 75.6 um apart per net, and the array supply
# VDDARRAY! only covers a 21 um strip of the macro: a stripe may miss it.
# So these macros get their own horizontal Metal5 stripes (not blocked by the
# macro, which only uses Metal1-Metal4), VDD and VSS every 15 um, connected
#   down: to the Metal4 power pins of the macro
#   up:   to the vertical TopMetal1 stripes of the core grid (about 9 per net
#         cross each macro)
# The BNN buffer macros (RM_IHPSG13_1P_256x64, 784 x 119 um: VDD! pins only
# 39 um, VDDARRAY! 73 um high) get the same grid.
define_pdn_grid -name fifo_sram -macro -cells {RM_IHPSG13_2P_64x32_c2 RM_IHPSG13_1P_256x64_c2_bm_bist} \
   -voltage_domains CORE
add_pdn_stripe -grid fifo_sram -layer Metal5 -width 2.0 -pitch 15.0 -offset 3.0
add_pdn_connect -grid fifo_sram -layers {Metal4 Metal5}
add_pdn_connect -grid fifo_sram -layers {Metal5 TopMetal1}

# -----------------------------------------------------------------------------
# Step 4: build the grid
# -----------------------------------------------------------------------------

pdngen

# -----------------------------------------------------------------------------
# Step 4b (only with pads): straps from the pad ring to the core ring
#   scripts/or_pad_straps.tcl: one strap per VDD/VSS pad, from the pad's
#   vdd/vss rail to the core ring. (add_pdn_ring -connect_to_pads would do
#   this, but creates no straps with the IHP pads: see that script.)
# -----------------------------------------------------------------------------

if {$pads} {
   source [file join [file dirname [info script]] or_pad_straps.tcl]
}

# -----------------------------------------------------------------------------
# Step 5: check
#   check_power_grid: is every power pin connected to the grid? A pin without
#   connection would be a cell (or macro) without power.
# -----------------------------------------------------------------------------

set dir "$pnr_dir/reports/2_pdn"
file mkdir $dir
foreach net {VDD VSS} {
   if {[catch {check_power_grid -net $net -error_file "$dir/check_$net.rpt"} err]} {
      puts "check_power_grid $net: $err"
   } else {
      puts "check_power_grid $net: OK"
   }
}

# -----------------------------------------------------------------------------
# Results
# -----------------------------------------------------------------------------

save_checkpoint 2_pdn
puts ""
report_stage    2_pdn
