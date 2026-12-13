# =============================================================================
# Which cells belong to which top-level module? (helper, not a flow stage)
#
# Use in the OpenROAD GUI, after loading a placed checkpoint:
#   source scripts/or_setup.tcl
#   load_checkpoint 4_place
#   source scripts/or_modules.tcl
# Every top-level module gets its own highlight colour, and a table with the
# cell count and area per module is printed (and written to
# build/pnr/reports/modules.rpt). Also works without the GUI (table only).
#
# The problem: synthesis flattens the design into one module (slang default),
# and the cells get generic names (_012345_). The module a cell came from is
# lost. But many nets keep their hierarchical name, e.g. the output of a
# register "i_npu_top.u_core.acc_q[3]". So we reconstruct it:
#   1. a cell connected to named nets belongs to the module of those nets
#      (majority vote)
#   2. a cell without named nets belongs to the module of its neighbours
#      (cells on the same nets), repeated a few rounds
# This is an approximation: cells at module borders may land in the wrong
# group. Exact module information would need a hierarchical netlist.
#
# Later checkpoints (repair, CTS, route): new buffers get generic names too,
# but sit on the nets they buffer, so steps 1 and 2 assign them to the module
# they serve. Two groups belong to no module and are listed separately:
#   (clock tree)      CTS buffers (drive a clock net) and dummy loads
#   (physical only)   cells without signal pins (filler, decap)
# =============================================================================

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]

# Nets with very many pins (reset, high-fanout signals) connect everything to
# everything: they are ignored for the neighbour vote.
set max_fanout 30

# Module of a net from its name: "i_npu_top.xyz" -> i_npu_top, else ""
proc net_module {net} {
   # With pads the core is the instance i_soc of chip_top: names start with
   # "i_soc/" (removed first)
   set name [regsub {^i_soc/} [$net getName] ""]
   if {[regexp {^\\?([A-Za-z0-9_]+)\.} $name -> m]} { return $m }
   return ""
}

# Signal nets of an instance (no power, no clock, no high-fanout nets).
# Clock nets connect flip-flops of all modules; after CTS their names
# (clknet_...) say nothing about the module.
proc inst_nets {inst} {
   set nets {}
   foreach it [$inst getITerms] {
      set n [$it getNet]
      if {$n eq "NULL" || [$n isSpecial]} continue
      if {[$n getSigType] eq "CLOCK"} continue
      if {[llength [$n getITerms]] > $::max_fanout} continue
      lappend nets $n
   }
   return $nets
}

# Most frequent non-empty entry of a list ("" if none)
proc majority {labels} {
   array set cnt {}
   foreach l $labels { if {$l ne ""} { incr cnt($l) } }
   set best ""; set bestn 0
   foreach {l n} [array get cnt] { if {$n > $bestn} { set best $l; set bestn $n } }
   return $best
}

# --- step 1: label cells by the names of their nets --------------------------
array set module {}
set pending {}
foreach inst [$block getInsts] {
   set name [$inst getName]
   if {[[$inst getMaster] isBlock]} {
      # SRAM macros: the instance name keeps the hierarchy
      regexp {^(?:i_soc/)?([A-Za-z0-9_]+)\.} $name -> module($name)
      continue
   }
   if {[[$inst getMaster] isPad]} {
      # I/O pads, corners, pad fillers
      set module($name) "(pad ring)"
      continue
   }
   # Cells added by the flow (later stages) that belong to no module:
   #   no signal pin connected (filler, decap, tap cells) -> (physical only)
   #   output drives a clock net (CTS buffers)            -> (clock tree)
   set has_signal 0; set drives_clock 0
   foreach it [$inst getITerms] {
      set n [$it getNet]
      if {$n eq "NULL" || [$n isSpecial]} continue
      set has_signal 1
      if {[$it isOutputSignal] && [$n getSigType] eq "CLOCK"} { set drives_clock 1 }
   }
   if {!$has_signal}  { set module($name) "(physical only)"; continue }
   if {$drives_clock} { set module($name) "(clock tree)";    continue }
   set labels {}
   foreach n [inst_nets $inst] { lappend labels [net_module $n] }
   set m [majority $labels]
   if {$m ne ""} { set module($name) $m } else { lappend pending $inst }
}
puts "Labelled by net names: [array size module], from neighbours: [llength $pending]"

# --- step 2: label the rest by their neighbours -------------------------------
for {set round 1} {$round <= 10 && [llength $pending] > 0} {incr round} {
   set still {}
   foreach inst $pending {
      set labels {}
      foreach n [inst_nets $inst] {
         foreach it [$n getITerms] {
            set other [[$it getInst] getName]
            if {[info exists module($other)]} { lappend labels $module($other) }
         }
      }
      set m [majority $labels]
      if {$m ne ""} { set module([$inst getName]) $m } else { lappend still $inst }
   }
   set pending $still
}
# Still unlabelled: cells only on clock nets are CTS dummy loads (they balance
# the load of a clock net), the rest is unknown
foreach inst $pending {
   set m "(unknown)"
   foreach it [$inst getITerms] {
      set n [$it getNet]
      if {$n ne "NULL" && ![$n isSpecial] && [$n getSigType] eq "CLOCK"} { set m "(clock tree)" }
   }
   set module([$inst getName]) $m
}

# --- step 3: table: cells and area per module --------------------------------
array set count {}; array set area {}
foreach inst [$block getInsts] {
   set m $module([$inst getName])
   set master [$inst getMaster]
   incr count($m)
   set a [expr {double([$master getWidth]) * [$master getHeight] / $dbu / $dbu}]
   if {[info exists area($m)]} { set area($m) [expr {$area($m) + $a}] } else { set area($m) $a }
}
set total 0.0
foreach m [array names area] { set total [expr {$total + $area($m)}] }
set mods [lsort -command {apply {{a b} {expr {$::area($b) > $::area($a) ? 1 : -1}}}} [array names area]]

file mkdir "$pnr_dir/reports"
set f [open "$pnr_dir/reports/modules.rpt" w]
puts $f [format "%-22s %8s %14s %7s" Module Cells "Area (um2)" Share]
foreach m $mods {
   puts $f [format "%-22s %8d %14.0f %6.1f%%" $m $count($m) $area($m) [expr {100 * $area($m) / $total}]]
}
close $f
set f [open "$pnr_dir/reports/modules.rpt"]; puts -nonewline [read $f]; close $f

# --- step 4: colour the modules in the GUI -----------------------------------
# The GUI has 8 highlight groups (0..7), each with its own colour.
if {![gui::enabled]} {
   puts "(no GUI: table only)"
} else {
   gui::clear_highlights -1
   array set members {}
   foreach name [array names module] { lappend members($module($name)) $name }
   set group 0
   foreach m $mods {
      if {[string index $m 0] eq "(" || $group > 7} continue
      puts "Highlight group $group: $m"
      foreach name $members($m) { gui::highlight_inst $name $group }
      incr group
   }
}
