# =============================================================================
# Stage 10 (gds), step 1: export the routed layout as DEF (OpenROAD)
#
# Called by run.sh (./run.sh gds). Standalone:
#   openroad -no_splash -exit asic/ihp130/scripts/or_gds.tcl
#
# Input:  build/pnr/8_drt.odb
# Output: build/gds/<top>.def
#         build/gds/libraries.txt (LEF and GDS files for the merge)
#
# DEF (Design Exchange Format) is the text form of the layout as OpenROAD
# sees it: the position of every cell, every routed wire and via, the power
# grid, the pins. The cells themselves are only names here (their inside is
# in the GDS files of the libraries); KLayout puts both together in the next
# step (scripts/kl_gds.py).
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

set gds_dir "$build_dir/gds"
file mkdir $gds_dir

puts "========================================================"
puts " GDS step 1: DEF export (OpenROAD)"
puts "========================================================"

load_checkpoint 8_drt
write_def "$gds_dir/${pnr_top}.def"
puts "Written: $gds_dir/${pnr_top}.def"

# The library files for the merge (one list for all stages, in or_setup.tcl)
set f [open "$gds_dir/libraries.txt" w]
foreach lef [concat [list $tech_lef] $cell_lefs] { puts $f "lef $lef" }
foreach gds $cell_gds {
   if {![file exists $gds]} { error "File not found: $gds" }
   puts $f "gds $gds"
}
close $f
puts "Written: $gds_dir/libraries.txt"
