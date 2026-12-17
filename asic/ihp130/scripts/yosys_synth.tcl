# =============================================================================
# Yosys synthesis script for the Edge-MPSoC ASIC flow (IHP SG13G2)
#
# Called by run.sh. Standalone, from the repository root:
#   yosys -m slang -c asic/ihp130/scripts/yosys_synth.tcl
#
# Yosys commands are called in Tcl with the prefix "yosys".
# =============================================================================

# -----------------------------------------------------------------------------
# Settings (taken from run.sh via env, with defaults for standalone use)
# -----------------------------------------------------------------------------

set script_dir [file dirname [file normalize [info script]]]
set flow_dir   [file normalize "$script_dir/.."]

proc env_or {name default} {
   if {[info exists ::env($name)]} { return $::env($name) }
   return $default
}

set repo_root  [env_or REPO_ROOT [file normalize "$flow_dir/../.."]]
set top        [env_or TOP       soc]
set build_dir  [env_or BUILD_DIR "$flow_dir/build"]
set pdk_root   [env_or PDK_ROOT  /opt/pdks]
set clk_ps     [env_or CLK_PERIOD_PS 7000]
# top-level parameters of soc, e.g. "BnnM=8 BnnN=64 BnnDataflow=1" (default: none)
set synth_params [env_or SYNTH_PARAMS ""]

# IHP SG13G2 standard cells, typical corner (1.20 V, 25 C)
set lib "$pdk_root/IHP-Open-PDK/ihp-sg13g2/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p20V_25C.lib"
if {![file exists $lib]} {
   error "Liberty file not found: $lib (run scripts/install_ihp_pdk.sh or set PDK_ROOT)"
}

# IHP SRAM macros (README, section Memories):
#   RM_IHPSG13_1P_1024x64_c2_bm_bist  1024 x 64 bit, main SRAMs (sram/sram_behavioral_ihp.sv)
#   RM_IHPSG13_2P_64x32_c2            64 x 32 bit, two ports, DMA FIFOs (sram/dma_fifo_mem_ihp.sv)
#   RM_IHPSG13_1P_256x64_c2_bm_bist   256 x 64 bit, BNN operand buffers (sram/bnn_buf_mem_ihp.sv)
set sram_libs {}
foreach m {RM_IHPSG13_1P_1024x64_c2_bm_bist RM_IHPSG13_2P_64x32_c2 RM_IHPSG13_1P_256x64_c2_bm_bist} {
   set f "$pdk_root/IHP-Open-PDK/ihp-sg13g2/libs.ref/sg13g2_sram/lib/${m}_typ_1p20V_25C.lib"
   if {![file exists $f]} {
      error "Liberty file not found: $f (run scripts/install_ihp_pdk.sh or set PDK_ROOT)"
   }
   lappend sram_libs $f
}

# Cells synthesis must not use (special purpose):
#   delay cells (hold fixing), signal hold, clock gates, scan flops,
#   antenna/fill/decap (physical only)
set dont_use {
   sg13g2_dlygate4sd*  sg13g2_sighold  sg13g2_lgcp_1  sg13g2_slgcp_1
   sg13g2_sdf*  sg13g2_antennanp  sg13g2_fill_*  sg13g2_decap_*
}
set dont_use_args {}
foreach c $dont_use { lappend dont_use_args -dont_use $c }

set filelist   "$flow_dir/sources_asic.f"
set report_dir "$build_dir/synth/reports"
file mkdir $report_dir

puts "========================================================"
puts " Yosys synthesis"
puts "   Top:        $top"
puts "   Filelist:   $filelist"
puts "   Liberty:    $lib"
puts "   SRAM:       [join $sram_libs "\n               "]"
puts "   Clock:      $clk_ps ps"
puts "   Reports:    $report_dir"
puts "========================================================"

# -----------------------------------------------------------------------------
# Step 1: read the design
#   - SystemVerilog frontend: yosys-slang (-F: paths relative to the .f file)
#   - SYNTHESIS hides simulation-only code
#   - SRAMs: the filelist selects sram/sram_behavioral_ihp.sv (main SRAMs) and
#     the DMA copies in dma/ with sram/dma_fifo_mem_ihp.sv (FIFOs), wrappers
#     around IHP SRAM macros. The macros are loaded first from their liberty as
#     blackboxes (-lib: name and ports only), so slang can resolve them.
#   - SPI clock inverter/mux: the filelist selects cells/pulp_clock_*.sv, which
#     instantiate fixed IHP cells. So the IHP standard cells are loaded here
#     too (as blackboxes: names and ports only).
#   - slang flattens the design into one module (default). This allows
#     constants (e.g. the address map) to propagate across module borders.
#     With --keep-hierarchy the cell count roughly doubles.
# -----------------------------------------------------------------------------

yosys read_liberty -lib $lib
foreach f $sram_libs { yosys read_liberty -lib $f }
set param_opts ""
foreach p $synth_params { append param_opts " -G $p" }
if {$param_opts ne ""} { puts "Top-level parameters:$param_opts" }
yosys read_slang -F $filelist -D SYNTHESIS --top $top {*}$param_opts
yosys hierarchy -check -top $top

yosys tee -o "$report_dir/01_read_stat.rpt" stat

# -----------------------------------------------------------------------------
# Step 2: generic synthesis (no PDK yet)
#   - optimizes and maps to Yosys' generic gates ($_AND_, $_DFF_P_, ...)
#   - the design is flat: the report shows totals for the whole SoC
# -----------------------------------------------------------------------------

yosys synth -top $top

yosys tee -o "$report_dir/02_generic_stat.rpt" stat
yosys write_verilog -noattr "$build_dir/synth/${top}_generic.v"

# -----------------------------------------------------------------------------
# Step 3: map to IHP standard cells
#   - dfflibmap: flip-flops -> IHP flops (all IHP flops have an async reset;
#     flops without reset get RESET_B tied to 1)
#   - abc: combinational logic -> IHP gates, timing-driven with the clock period
#   - hilomap: constants -> tie cells, needed for place & route
# -----------------------------------------------------------------------------

# The IHP cells are already loaded as blackboxes (step 1, read_liberty -lib):
# Yosys knows their names and ports, so the netlist can instantiate them.
# The mapping commands below read the liberty again for functions and timing.

# Replace the generic flip-flops ($_DFF_*) with IHP flops from the liberty.
# Yosys picks the cell whose ff() group fits (here: sg13g2_dfrbpq_1).
# Missing features are added: a flop without reset gets RESET_B tied to 1.
# Runs before abc, because abc only handles combinational logic.
yosys dfflibmap -liberty $lib {*}$dont_use_args

# Map all combinational logic ($_AND_, $_MUX_, ...) to IHP gates with ABC.
# ABC reads function, area and delay tables from the liberty and optimizes
# the logic so that paths fit into the clock period (-D, in ps).
# -dont_use keeps the special-purpose cells out (list above).
yosys abc -liberty $lib -D $clk_ps {*}$dont_use_args

# Remove wires and cells left unused after mapping.
yosys opt_clean

# Replace constant 1/0 drivers with tie cells (sg13g2_tiehi / sg13g2_tielo).
# In a layout, a gate input cannot be wired straight to VDD/VSS; it needs a
# tie cell. -singleton: one tie cell per value for the whole design
# (OpenROAD later splits the high fanout, see repair_tie_fanout).
yosys hilomap -singleton -hicell sg13g2_tiehi L_HI -locell sg13g2_tielo L_LO

# Undefined values (x) left in the design are set to 0, so the netlist has
# only defined signals.
yosys setundef -zero

# Split multi-bit ports into single-bit ports (e.g. data[7:0] -> data[0] ...
# data[7]). Place & route tools work with single-bit pins.
yosys splitnets -ports

# Final cleanup: also remove unused wires that still carry names (-purge).
yosys opt_clean -purge

# Check: no generic Yosys cells ($_AND_, $_DFF_, ...) may be left.
# If one is left, Yosys stops here with an error.
yosys select -assert-none t:\$_*

# Cell statistics; with -liberty it also adds up the cell areas (in um^2),
# here for the standard cells and the SRAM macros.
# tee -o writes the output into the report file as well.
set stat_libs [list -liberty $lib]
foreach f $sram_libs { lappend stat_libs -liberty $f }
yosys tee -o "$report_dir/03_mapped_stat.rpt" stat {*}$stat_libs

# Write the gate-level netlist (input for OpenSTA / OpenROAD). The options
# keep it plain for other tools: no attributes (-noattr), no expressions
# such as assign a = b & c (-noexpr), no hex or decimal constants
# (-nohex, -nodec; constants are written as bits).
yosys write_verilog -noattr -noexpr -nohex -nodec "$build_dir/synth/${top}_netlist.v"

# -----------------------------------------------------------------------------
# Next: static timing analysis (./run.sh sta, scripts/sta.tcl), then place &
# route with OpenROAD (./run.sh floorplan ... ).
# -----------------------------------------------------------------------------
