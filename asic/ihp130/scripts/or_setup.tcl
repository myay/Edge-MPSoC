# =============================================================================
# Common setup for all OpenROAD stages (IHP SG13G2)
#
# Sourced at the start of every or_<stage>.tcl script. Defines:
#   - settings and file paths (from run.sh via env, with defaults)
#   - load_netlist:     read the synthesis netlist (first stage only)
#   - load_checkpoint:  continue from the result of an earlier stage
#   - save_checkpoint:  store the result of this stage
#   - report_stage:     same short report after every stage
#
# Each stage reads the checkpoint (.odb) of the stage before and writes its
# own. So every stage can be run, inspected and repeated on its own:
#   build/pnr/1_floorplan.odb -> 2_... -> 3_... -> ...
# =============================================================================

set script_dir [file dirname [file normalize [info script]]]
set flow_dir   [file normalize "$script_dir/.."]

proc env_or {name default} {
   if {[info exists ::env($name)]} { return $::env($name) }
   return $default
}

set top        [env_or TOP       soc]
set build_dir  [env_or BUILD_DIR "$flow_dir/build"]
set pdk_root   [env_or PDK_ROOT  /opt/pdks]

set netlist    "$build_dir/synth/${top}_netlist.v"
set sdc        "$flow_dir/constraints/${top}.sdc"

# Pads (PADS=1, default): place & route the whole chip, chip_top
# (chip/chip_top.v): the synthesized core soc plus the I/O pad ring.
# PADS=0: only the core (block level), with pins at the die edge.
set pads       [env_or PADS 1]
set pnr_top    [expr {$pads ? "chip_top" : $top}]
set chip_top_v "$flow_dir/chip/chip_top.v"
set pnr_dir    "$build_dir/pnr"
file mkdir $pnr_dir

# -----------------------------------------------------------------------------
# PDK files
#   LEF (Library Exchange Format): the physical view of the technology
#     tech LEF:  metal layers, vias, routing pitches, the placement site
#     cell LEF:  size and pin positions of every cell / macro (no transistors)
#   Liberty: the timing view (same files as for STA). All stages use the
#     typical corner; the corner check (or_corners.tcl) sets PNR_CORNER to
#     load the fast or slow liberty files instead.
# -----------------------------------------------------------------------------

set libs_ref "$pdk_root/IHP-Open-PDK/ihp-sg13g2/libs.ref"
set tech_lef  "$libs_ref/sg13g2_stdcell/lef/sg13g2_tech.lef"
set cell_lefs [list \
   "$libs_ref/sg13g2_stdcell/lef/sg13g2_stdcell.lef" \
   "$libs_ref/sg13g2_sram/lef/RM_IHPSG13_1P_1024x64_c2_bm_bist.lef" \
   "$libs_ref/sg13g2_sram/lef/RM_IHPSG13_1P_2048x64_c2_bm_bist.lef" \
   "$libs_ref/sg13g2_sram/lef/RM_IHPSG13_2P_64x32_c2.lef" \
]
if {$pads} { lappend cell_lefs "$libs_ref/sg13g2_io/lef/sg13g2_io.lef" }

# Wire resistance / capacitance (not in the IHP PDK; from OpenROAD-flow-scripts,
# installed by scripts/install_orfs_ihp_data.sh into $PDK_ROOT):
#   setRC.tcl               R and C per um for every metal layer and via,
#                           calibrated against the extraction: used for the
#                           wire estimates before routing (place ... grt)
#   IHP_rcx_patterns.rules  extraction rules for OpenRCX (stage final)
set orfs_ihp  [env_or ORFS_IHP_DIR "$pdk_root/ORFS-ihp-sg13g2/flow/platforms/ihp-sg13g2"]
set set_rc    "$orfs_ihp/setRC.tcl"
set rcx_rules "$orfs_ihp/IHP_rcx_patterns.rules"
#   bondpad_70x70.lef       bond pad in front of every I/O pad (the IHP pad
#                           cells have none), with pads only
set bondpad_lef "$orfs_ihp/lef/bondpad_70x70.lef"
foreach f [list $set_rc $rcx_rules $bondpad_lef] {
   if {![file exists $f]} {
      error "File not found: $f (run scripts/install_orfs_ihp_data.sh or set PDK_ROOT)"
   }
}
if {$pads} { lappend cell_lefs $bondpad_lef }

# GDS: the full layout of every cell / macro (all layers down to the
# transistors), one file per library; only needed for the GDS stage
set cell_gds [list \
   "$libs_ref/sg13g2_stdcell/gds/sg13g2_stdcell.gds" \
   "$libs_ref/sg13g2_sram/gds/RM_IHPSG13_1P_1024x64_c2_bm_bist.gds" \
   "$libs_ref/sg13g2_sram/gds/RM_IHPSG13_1P_2048x64_c2_bm_bist.gds" \
   "$libs_ref/sg13g2_sram/gds/RM_IHPSG13_2P_64x32_c2.gds" \
]
if {$pads} {
   lappend cell_gds "$libs_ref/sg13g2_io/gds/sg13g2_io.gds" "$orfs_ihp/gds/bondpad_70x70.gds"
}
#   typ:  1.20 V,  25 C
#   slow: 1.08 V, 125 C  worst case for setup
#   fast: 1.32 V, -40 C  (SRAM: -55 C)  worst case for hold
#   I/O pads: same core voltage, I/O supply 3.3 V (slow 3.0 V, fast 3.6 V)
set pnr_corner [env_or PNR_CORNER typ]
switch $pnr_corner {
   typ  { set stdcell_corner typ_1p20V_25C;   set sram_corner typ_1p20V_25C
          set io_corner typ_1p2V_3p3V_25C }
   slow { set stdcell_corner slow_1p08V_125C; set sram_corner slow_1p08V_125C
          set io_corner slow_1p08V_3p0V_125C }
   fast { set stdcell_corner fast_1p32V_m40C; set sram_corner fast_1p32V_m55C
          set io_corner fast_1p32V_3p6V_m40C }
   default { error "Unknown corner: $pnr_corner (available: typ slow fast)" }
}
set libs [list \
   "$libs_ref/sg13g2_stdcell/lib/sg13g2_stdcell_${stdcell_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_1P_1024x64_c2_bm_bist_${sram_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_1P_2048x64_c2_bm_bist_${sram_corner}.lib" \
   "$libs_ref/sg13g2_sram/lib/RM_IHPSG13_2P_64x32_c2_${sram_corner}.lib" \
]
if {$pads} {
   lappend libs "$libs_ref/sg13g2_io/lib/sg13g2_io_${io_corner}.lib"
   if {![file exists $chip_top_v]} { error "File not found: $chip_top_v" }
}
foreach f [concat [list $tech_lef] $cell_lefs $libs [list $sdc]] {
   if {![file exists $f]} { error "File not found: $f" }
}

# The buffers at the SRAM macro outputs (or_repair.tcl) are dont_touch. Each
# later global_connect skips them with warning ODB-0383 (one per buffer and
# stage); their power pins are already connected in the repair stage.
suppress_message ODB 383

# Placement site of the standard cells (from the cell LEF):
# 0.48 um wide (one Metal2 track), 3.78 um high (one cell row)
set site CoreSite

# -----------------------------------------------------------------------------
# Loading and saving
# -----------------------------------------------------------------------------

# First stage: start from the synthesis netlist
proc load_netlist {} {
   read_lef $::tech_lef
   foreach lef $::cell_lefs { read_lef $lef }
   foreach lib $::libs { read_liberty $lib }
   if {![file exists $::netlist]} { error "Netlist not found: $::netlist (run synth first)" }
   read_verilog $::netlist
   # With pads: chip_top (pads + soc) on top; link_design flattens it, the
   # core cells get the prefix of the soc instance (i_soc/...)
   if {$::pads} { read_verilog $::chip_top_v }
   link_design $::pnr_top
   read_sdc $::sdc
}

# Later stages: continue from the checkpoint of an earlier stage.
# The .odb contains LEF data, netlist and layout, but no timing data:
# liberty and SDC are read again.
proc load_checkpoint {name} {
   set odb "$::pnr_dir/${name}.odb"
   if {![file exists $odb]} { error "Checkpoint not found: $odb (run the previous stage first)" }
   read_db $odb
   foreach lib $::libs { read_liberty $lib }
   read_sdc $::sdc
}

proc save_checkpoint {name} {
   write_db "$::pnr_dir/${name}.odb"
   puts "Checkpoint written: $::pnr_dir/${name}.odb"
}

# -----------------------------------------------------------------------------
# Reports after every stage: build/pnr/reports/<stage>/
# -----------------------------------------------------------------------------

# Wire resistance / capacitance for the estimates before routing: the
# calibrated values of setRC.tcl (per layer and via for global routing,
# set_layer_rc; an average for signals and clocks for placement,
# set_wire_rc). The tech LEF values (set_wire_rc -layer ...) were too
# optimistic: after routing, the extraction gave -2.2 ns where the LEF-based
# estimate gave -0.04 ns, the setRC.tcl values -2.6 ns.
proc set_wire_models {} {
   source $::set_rc
}

# Wire estimates for timing before routing (stages place, repair, cts):
# every wire's length comes from the cell positions, its resistance and
# capacitance per um from set_wire_models.
proc estimate_wires {} {
   set_wire_models
   estimate_parasitics -placement
}

# After CTS (stages cts, route, ...): use the real clock tree in STA.
# load_checkpoint reads constraints/soc.sdc again, which describes ideal
# clocks; every stage after CTS calls this right after loading.
#   set_propagated_clock: clock arrival through the clock tree buffers
#   clock uncertainty: in the SDC (0.25 ns) it covers jitter AND the expected
#   skew of the future clock tree. Now the real skew is computed, so only
#   jitter and a small margin remain (otherwise skew is counted twice).
set post_cts_uncertainty 0.1
proc use_real_clocks {} {
   set_propagated_clock [all_clocks]
   set_clock_uncertainty $::post_cts_uncertainty [all_clocks]
}

# Timing summary (typical corner) of a stage: timing.rpt (printed),
# setup_paths.rpt (worst paths, stage by stage), drv_violations.rpt
# (max slew / capacitance / fanout)
proc report_timing_stage {name title} {
   set dir "$::pnr_dir/reports/$name"
   file mkdir $dir
   set f [open "$dir/timing.rpt" w]
   puts $f "Timing $title (typical corner)"
   puts $f [format "worst slack max (setup): %10.3f ns" [sta::worst_slack -max]]
   puts $f [format "worst slack min (hold):  %10.3f ns" [sta::worst_slack -min]]
   puts $f [format "tns max:                 %10.3f ns" [sta::total_negative_slack -max]]
   puts $f [format "max slew violations:     %10d"    [sta::max_slew_violation_count]]
   puts $f [format "max cap violations:      %10d"    [sta::max_capacitance_violation_count]]
   close $f
   report_checks -path_delay max -group_path_count 3 -format full_clock_expanded \
      -fields {fanout cap slew} -digits 3 > "$dir/setup_paths.rpt"
   report_check_types -max_slew -max_capacitance -max_fanout -violators \
      > "$dir/drv_violations.rpt"
   set f [open "$dir/timing.rpt"]; puts -nonewline [read $f]; close $f
}

proc report_stage {name} {
   set dir "$::pnr_dir/reports/$name"
   file mkdir $dir

   set block [ord::get_db_block]
   set dbu   [$block getDbUnitsPerMicron]
   set die   [$block getDieArea]
   set core  [$block getCoreArea]

   # Area: sum of the cell sizes from the LEF, split into standard cells,
   # macros, filler cells (LEF CLASS CORE SPACER, inserted in stage drt) and
   # I/O pad ring cells (pads, corners, pad fillers; outside the core).
   # Utilization = how much of the core area the cells cover (without the
   # fillers: they only fill the gaps).
   set std_area 0.0; set std_count 0
   set fil_area 0.0; set fil_count 0
   set mac_area 0.0; set mac_count 0
   set pad_area 0.0; set pad_count 0
   foreach inst [$block getInsts] {
      set m [$inst getMaster]
      set a [expr {double([$m getWidth]) * [$m getHeight] / $dbu / $dbu}]
      if {[$m isBlock]} {
         set mac_area [expr {$mac_area + $a}]; incr mac_count
      } elseif {[$m isPad]} {
         set pad_area [expr {$pad_area + $a}]; incr pad_count
      } elseif {[$m isFiller]} {
         set fil_area [expr {$fil_area + $a}]; incr fil_count
      } else {
         set std_area [expr {$std_area + $a}]; incr std_count
      }
   }
   set die_area  [expr {double([$die dx])  * [$die dy]  / $dbu / $dbu}]
   set core_area [expr {double([$core dx]) * [$core dy] / $dbu / $dbu}]
   set free_area [expr {$core_area - $mac_area}]

   set f [open "$dir/area.rpt" w]
   puts $f "Stage: $name"
   puts $f [format "Die area:              %12.0f um2  (%.3f mm2)" $die_area  [expr {$die_area / 1e6}]]
   puts $f [format "Core area:             %12.0f um2  (%.3f mm2)" $core_area [expr {$core_area / 1e6}]]
   puts $f [format "Macros:        %6d  %12.0f um2" $mac_count $mac_area]
   puts $f [format "Standard cells:%6d  %12.0f um2" $std_count $std_area]
   if {$fil_count > 0} {
      puts $f [format "Filler cells:  %6d  %12.0f um2  (gaps in the rows)" $fil_count $fil_area]
   }
   if {$pad_count > 0} {
      puts $f [format "Pad ring cells:%6d  %12.0f um2  (pads, corners, fillers)" $pad_count $pad_area]
   }
   puts $f [format "Utilization (all cells / core):          %5.1f %%" [expr {100 * ($mac_area + $std_area) / $core_area}]]
   puts $f [format "Utilization (std cells / core - macros): %5.1f %%" [expr {100 * $std_area / $free_area}]]
   close $f
   set f [open "$dir/area.rpt"]; puts -nonewline [read $f]; close $f

   # Picture of the whole die (needs OpenROAD with GUI support; skipped otherwise)
   set area  [list [expr {[$die xMin] / double($dbu)}] [expr {[$die yMin] / double($dbu)}] \
                   [expr {[$die xMax] / double($dbu)}] [expr {[$die yMax] / double($dbu)}]]
   if {[catch {save_image -area $area -width 1200 "$dir/layout.png"} err]} {
      puts "Note: no layout image ($err)"
   } else {
      puts "Layout image:  $dir/layout.png"
   }
}
