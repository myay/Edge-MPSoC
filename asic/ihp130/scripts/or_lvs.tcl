# =============================================================================
# LVS, step 1: the reference netlist as SPICE (OpenROAD write_cdl)
#
# Called by run.sh (./run.sh lvs). Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_lvs.tcl
#
# Input:  build/pnr/8_drt.odb (the routed design, same as in the GDS)
# Output: build/lvs/<top>.cdl (complete: library netlists + chip)
#
# LVS compares the layout with a netlist down to the transistors. OpenROAD
# writes the netlist of the chip as CDL (a SPICE dialect): one line per cell
# instance with its nets, including the supply nets (VDD, VSS, IOVDD,
# IOVSS). write_cdl writes only this chip level; the transistors inside each
# cell come from the CDL files of the libraries (PDK), copied in front of it
# into one file:
#   standard cells, SRAM macros, I/O pads, and a stub for the bond pad (metal
#   only, no devices, no CDL in the PDK)
# -include_fillers: fill and decap cells are written too. The decaps
# (sg13g2_decap_*) contain transistors (gate capacitors between VDD and VSS),
# which the layout extraction finds; the reference must have them as well.
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

set lvs_dir "$build_dir/lvs"
file mkdir $lvs_dir

puts "========================================================"
puts " LVS step 1: reference netlist (OpenROAD write_cdl)"
puts "========================================================"

load_checkpoint 8_drt

# CDL of every library (the same libraries as for LEF and GDS)
set cdl_files [list \
   "$libs_ref/sg13g2_stdcell/cdl/sg13g2_stdcell.cdl" \
   "$libs_ref/sg13g2_sram/cdl/RM_IHPSG13_1P_1024x64_c2_bm_bist.cdl" \
   "$libs_ref/sg13g2_sram/cdl/RM_IHPSG13_1P_2048x64_c2_bm_bist.cdl" \
   "$libs_ref/sg13g2_sram/cdl/RM_IHPSG13_2P_64x32_c2.cdl" \
]
if {$pads} {
   lappend cdl_files "$libs_ref/sg13g2_io/cdl/sg13g2_io.cdl"
   set stub "$lvs_dir/bondpad_70x70.cdl"
   set f [open $stub w]
   puts $f "* Bond pad: metal only, no devices"
   puts $f ".SUBCKT bondpad_70x70 pad"
   puts $f ".ENDS"
   close $f
   lappend cdl_files $stub
}
foreach f $cdl_files {
   if {![file exists $f]} { error "File not found: $f" }
}

write_cdl -include_fillers -masters $cdl_files "$lvs_dir/${pnr_top}_top.cdl"

# One file: library subcircuits first, then the chip. Every subcircuit only
# once: the two SRAM netlists share their building blocks (e.g.
# RSC_IHPSG13_CBUFX4), and LVS stops at a second definition.
set out [open "$lvs_dir/${pnr_top}.cdl" w]
set seen [dict create]
set skipped 0
foreach f [concat $cdl_files [list "$lvs_dir/${pnr_top}_top.cdl"]] {
   set in [open $f r]
   puts $out "* ---- [file tail $f]"
   set skip 0
   while {[gets $in line] >= 0} {
      if {[regexp -nocase {^\.subckt\s+(\S+)} $line -> name]} {
         set key [string toupper $name]
         if {[dict exists $seen $key]} { set skip 1; incr skipped } else { dict set seen $key 1 }
      }
      if {!$skip} { puts $out $line }
      if {[regexp -nocase {^\.ends} $line]} { set skip 0 }
   }
   close $in
   puts $out ""
}
close $out
puts "Written: $lvs_dir/${pnr_top}.cdl ([dict size $seen] subcircuits, $skipped duplicates skipped)"
