# =============================================================================
# Pad ring (OpenROAD ICeWall), sourced by or_floorplan.tcl for chip_top
#
# A real chip is connected to its package by bond wires. Every signal and
# supply goes through an I/O pad cell at the die edge (IHP sg13g2_io):
#   - a bond pad area for the wire, ESD protection, a driver (output) or a
#     receiver with level shifting (input): the pads run at 3.3 V (IOVDD),
#     the core at 1.2 V (VDD)
#   - every pad is 80 um wide and 180 um deep; the ring around the core is
#     closed by corner cells (180 x 180 um) and pad fillers
#   - the pad cells touch each other (abutment): their supply rails
#     (vdd, vss, iovdd, iovss) form four continuous rings around the chip
# Signal pads are instances in chip/chip_top.v; power pads, corners and
# fillers are added here (they have no signal connection).
# =============================================================================

set io_lef_dir "$libs_ref/sg13g2_io/lef"

# -----------------------------------------------------------------------------
# Step 1: pad rows along the four die edges
#   make_io_sites creates one row per edge (IO_NORTH, IO_EAST, IO_SOUTH,
#   IO_WEST) of 1 um wide pad sites, plus four corner rows. Pads are placed
#   into these rows like standard cells into core rows.
# -----------------------------------------------------------------------------

make_io_sites -horizontal_site sg13g2_ioSite -vertical_site sg13g2_ioSite \
   -corner_site sg13g2_cornerSite -offset 0

# -----------------------------------------------------------------------------
# Step 2: the pads
#   Position = lower (south/north) or left (east/west) corner of the pad
#   along its edge, in um from the die origin. Chosen by hand:
#   - signal pads grouped by function: SPI at the top through the gap
#     between the SRAMs, SPI inputs and mode outputs on the left, clock and
#     reset on the right, trap at the bottom. Placement then pulls the logic
#     of each port towards its pad (in the core flow, PADS=0, it is the other
#     way round: the pins follow the logic)
#   - on every edge one pad of each supply: VDD/VSS feed the core,
#     IOVDD/IOVSS feed the pad drivers. Supply on all four edges keeps the
#     current paths short (IR drop) and gives every bond wire a short return.
#   Rows: IO_NORTH/IO_SOUTH run along x, IO_EAST/IO_WEST along y.
# -----------------------------------------------------------------------------

# {row location instance [master for pads not in the netlist]}
set pad_list {
   {IO_NORTH  400 pad_iovdd_n  sg13g2_IOPadIOVdd}
   {IO_NORTH  500 pad_vdd_n    sg13g2_IOPadVdd}
   {IO_NORTH  780 pad_spi_sdo0_o}
   {IO_NORTH  870 pad_spi_sdo1_o}
   {IO_NORTH  960 pad_spi_sclk_i}
   {IO_NORTH 1050 pad_spi_cs_i}
   {IO_NORTH 1140 pad_spi_sdo2_o}
   {IO_NORTH 1230 pad_spi_sdo3_o}
   {IO_NORTH 1500 pad_vss_n    sg13g2_IOPadVss}
   {IO_NORTH 1600 pad_iovss_n  sg13g2_IOPadIOVss}

   {IO_WEST   400 pad_iovdd_w  sg13g2_IOPadIOVdd}
   {IO_WEST   500 pad_vdd_w    sg13g2_IOPadVdd}
   {IO_WEST   600 pad_vss_w    sg13g2_IOPadVss}
   {IO_WEST   700 pad_iovss_w  sg13g2_IOPadIOVss}
   {IO_WEST  1135 pad_spi_sdi3_i}
   {IO_WEST  1225 pad_spi_sdi0_i}
   {IO_WEST  1315 pad_spi_sdi1_i}
   {IO_WEST  1405 pad_spi_sdi2_i}
   {IO_WEST  1495 pad_spi_mode_o_1}
   {IO_WEST  1585 pad_spi_mode_o_0}
   {IO_WEST  1675 pad_test_mode_i}

   {IO_EAST   500 pad_clk_i}
   {IO_EAST   590 pad_rst_ni}
   {IO_EAST  1200 pad_iovdd_e  sg13g2_IOPadIOVdd}
   {IO_EAST  1300 pad_vdd_e    sg13g2_IOPadVdd}
   {IO_EAST  1400 pad_vss_e    sg13g2_IOPadVss}
   {IO_EAST  1500 pad_iovss_e  sg13g2_IOPadIOVss}

   {IO_SOUTH  400 pad_iovdd_s  sg13g2_IOPadIOVdd}
   {IO_SOUTH  500 pad_vdd_s    sg13g2_IOPadVdd}
   {IO_SOUTH 1010 pad_cpu_trap_o}
   {IO_SOUTH 1500 pad_vss_s    sg13g2_IOPadVss}
   {IO_SOUTH 1600 pad_iovss_s  sg13g2_IOPadIOVss}
}

foreach p $pad_list {
   lassign $p row loc name master
   if {$master ne ""} {
      place_pad -row $row -location $loc -master $master $name
   } else {
      place_pad -row $row -location $loc $name
   }
}

# -----------------------------------------------------------------------------
# Step 3: corners and fillers
#   The corner cells connect the rails of two edges. Pad fillers (50, 20, 10,
#   5, 2 and 1 um wide; the number in the name is the width x 200)
#   fill every gap, so the rails are continuous.
# -----------------------------------------------------------------------------

place_corners sg13g2_Corner
set io_fill {sg13g2_Filler10000 sg13g2_Filler4000 sg13g2_Filler2000
             sg13g2_Filler1000 sg13g2_Filler400 sg13g2_Filler200}
foreach row {IO_NORTH IO_EAST IO_SOUTH IO_WEST} {
   place_io_fill -row $row {*}$io_fill
}

# -----------------------------------------------------------------------------
# Step 4: connections
#   connect_by_abutment: the touching rails of neighbouring pads form the
#   four supply rings (vdd, vss, iovdd, iovss). It creates one net per ring
#   with a generated name (IO_CORNER_..._INST.vdd_RING); they are renamed to the
#   supply nets: VDD/VSS (core, 1.2 V) and IOVDD/IOVSS (pad drivers, 3.3 V).
#   place_io_terminals: the top-level ports (bterms) of chip_top are put on
#   the "pad" pin of their pad cell, i.e. where the bond wire will land; the
#   supply ports VDD, VSS, IOVDD, IOVSS on the bond area of the power pads.
#   remove_io_rows: the pad rows are no longer needed.
# -----------------------------------------------------------------------------

connect_by_abutment
foreach net [[ord::get_db_block] getNets] {
   if {[regexp {\.(vdd|vss|iovdd|iovss)_RING$} [$net getName] -> pin]} {
      set name [string toupper $pin]
      $net rename $name
      $net setSpecial
      $net setSigType [expr {[string match *dd $pin] ? "POWER" : "GROUND"}]
   }
}
place_io_terminals */pad

# Supply ports: place_io_terminals only handles signals, so the chip-level
# ports VDD, VSS, IOVDD and IOVSS are created here, with one pin on the bond
# area of every power pad (TopMetal2, 70 x 3 um at the die edge, like the
# "pad" pin of the signal pads). This is where the supply enters the chip.
set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set tm2   [[[ord::get_db] getTech] findLayer TopMetal2]
foreach {pattern name} {pad_vdd_* VDD pad_vss_* VSS pad_iovdd_* IOVDD pad_iovss_* IOVSS} {
   set net   [$block findNet $name]
   set bterm [odb::dbBTerm_create $net $name]
   $bterm setSigType [$net getSigType]
   $bterm setIoType INOUT
   foreach inst [$block getInsts] {
      if {![string match $pattern [$inst getName]]} continue
      set bb [$inst getBBox]
      set xl [$bb xMin]; set yl [$bb yMin]; set xh [$bb xMax]; set yh [$bb yMax]
      set d3 [expr {3 * $dbu}]; set d5 [expr {5 * $dbu}]; set d75 [expr {75 * $dbu}]
      # The orientation tells the edge: R0 south, MX north, R90 east, MXR90 west
      switch [$inst getOrient] {
         R0    { set r [list [expr {$xl+$d5}] $yl [expr {$xl+$d75}] [expr {$yl+$d3}]] }
         MX    { set r [list [expr {$xl+$d5}] [expr {$yh-$d3}] [expr {$xl+$d75}] $yh] }
         R90   { set r [list [expr {$xh-$d3}] [expr {$yl+$d5}] $xh [expr {$yl+$d75}]] }
         MXR90 { set r [list $xl [expr {$yl+$d5}] [expr {$xl+$d3}] [expr {$yl+$d75}]] }
      }
      set bpin [odb::dbBPin_create $bterm]
      odb::dbBox_create $bpin $tm2 {*}$r
      $bpin setPlacementStatus FIRM
   }
   puts "Supply port $name: [llength [$bterm getBPins]] pins"
}
remove_io_rows
