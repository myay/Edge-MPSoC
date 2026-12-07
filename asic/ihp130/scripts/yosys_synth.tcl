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

set filelist   "$flow_dir/sources_asic.f"
set report_dir "$build_dir/synth/reports"
file mkdir $report_dir

puts "========================================================"
puts " Yosys synthesis"
puts "   Top:        $top"
puts "   Filelist:   $filelist"
puts "   Reports:    $report_dir"
puts "========================================================"

# -----------------------------------------------------------------------------
# Step 1: read the design
#   - SystemVerilog frontend: yosys-slang (-F: paths relative to the .f file)
#   - SYNTHESIS hides simulation-only code
#   - SRAMs are blackboxed via the filelist (asic/stubs/sram_behavioral_bb.sv)
#   - slang flattens the design into one module (default). This allows
#     constants (e.g. the address map) to propagate across module borders.
#     With --keep-hierarchy the cell count roughly doubles.
# -----------------------------------------------------------------------------

yosys read_slang -F $filelist -D SYNTHESIS --top $top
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
# Next steps (added one by one):
#   Step 3: map to IHP standard cells      (dfflibmap / abc with liberty)
#   Step 4: write the netlist for OpenSTA / OpenROAD
# -----------------------------------------------------------------------------
