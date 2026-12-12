# =============================================================================
# Corner check (OpenROAD): timing and power of a checkpoint at one corner
#
# Called by run.sh (./run.sh corners: typ, fast and slow, one run each).
# Standalone:
#   PNR_CORNER=fast openroad -no_splash -exit asic/ihp130/scripts/or_corners.tcl
#
# Input:  build/pnr/<CHECKPOINT>.odb   (env CHECKPOINT, default 6_cts)
# Output: build/pnr/reports/corners/<checkpoint>_<corner>.rpt (+ worst paths)
#
# All place & route stages optimize at the typical corner only. Real chips
# are slower or faster, depending on process, voltage and temperature:
#   slow corner: worst case for setup (paths too slow)
#   fast corner: worst case for hold  (paths too fast)
# "Timing met" always means "met at which corner". This check only reports;
# repairing at all corners at once (multi-corner) belongs to the final STA
# after routing.
# The checkpoint must be after CTS (real clocks are used).
# =============================================================================

source [file join [file dirname [info script]] or_setup.tcl]

set checkpoint [env_or CHECKPOINT 6_cts]

puts "========================================================"
puts " Corner check: $checkpoint at corner $pnr_corner"
puts "========================================================"

load_checkpoint $checkpoint
use_real_clocks
estimate_wires

set dir "$pnr_dir/reports/corners"
file mkdir $dir
set base "$dir/${checkpoint}_${pnr_corner}"

# -----------------------------------------------------------------------------
# Timing: worst slack, total negative slack, violating endpoints
# -----------------------------------------------------------------------------

set f [open "$base.rpt" w]
puts $f "Checkpoint $checkpoint, corner $pnr_corner ($stdcell_corner), estimated wires"
puts $f [format "worst slack setup:        %10.3f ns" [sta::worst_slack -max]]
puts $f [format "worst slack hold:         %10.3f ns" [sta::worst_slack -min]]
puts $f [format "tns setup:                %10.3f ns" [sta::total_negative_slack -max]]
puts $f [format "tns hold:                 %10.3f ns" [sta::total_negative_slack -min]]
puts $f [format "violating endpoints setup: %9d"    [sta::endpoint_violation_count max]]
puts $f [format "violating endpoints hold:  %9d"    [sta::endpoint_violation_count min]]
close $f

report_checks -path_delay max -format full_clock_expanded -digits 3 > "${base}_setup_path.rpt"
report_checks -path_delay min -format full_clock_expanded -digits 3 > "${base}_hold_path.rpt"

# -----------------------------------------------------------------------------
# Power, split into groups:
#   Sequential     flip-flops (incl. their internal clock power)
#   Combinational  logic gates and signal buffers
#   Clock          clock tree buffers (the clock switches every cycle)
#   Macro          SRAMs
# Activities are the OpenSTA defaults (no simulation data): a rough estimate.
# -----------------------------------------------------------------------------

report_power -digits 4 >> "$base.rpt"

set f [open "$base.rpt"]; puts -nonewline [read $f]; close $f
