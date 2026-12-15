# =============================================================================
# Straps from the pad ring to the core ring (sourced by or_pdn.tcl, with pads)
#
# Every VDD/VSS pad feeds the vdd/vss rail of the pad ring. A strap (a short,
# wide piece of top metal) connects that rail to the core ring, so the supply
# reaches the core:
#   bond wire -> VDD pad -> vdd rail (pad ring) -> strap -> VDD core ring
#   -> stripes -> rails -> cells
#
# Why by hand: add_pdn_ring -connect_to_pads plans these straps, but creates
# none with the IHP pads. The pad LEF blocks (OBS) TopMetal1 over the whole
# pad, including the area above its vdd/vss pins, so the tool may not place
# the via there.
#
# All positions are measured as "depth": distance from the outer edge of the
# pad (the side of the bond pad), towards the core. The IHP pads have their
# core-side rails on TopMetal1 (from the LEF: vdd at depth 140-158 um, vss at
# 160-178 um); the core ring has VDD outside (~214-219 um) and VSS inside
# (~221-226 um). Both are read from the database, not hard-coded. (The pads
# sit 140 um inside the die, see or_padring.tcl: seen from the die edge,
# every depth is 140 um larger.)
# =============================================================================

set ps_block [ord::get_db_block]
set ps_dbu   [$ps_block getDbUnitsPerMicron]
set ps_tech  [[ord::get_db] getTech]
set ps_tm1   [$ps_tech findLayer TopMetal1]
set ps_tm2   [$ps_tech findLayer TopMetal2]
set ps_via   [$ps_tech findVia TopVia2EWNS]
set ps_die   [$ps_block getDieArea]

set strap_width   20.0   ;# um, along the die edge
set strap_space    2.0   ;# um, min. distance to metal of the other net
set via_pitch      1.96  ;# um, TopVia2: cut 0.9 + spacing 1.06
set via_half       0.95  ;# um, half size of the TopVia2EWNS landing pads

# Edge of a pad from its orientation (see or_padring.tcl)
proc ps_side {inst} {
   switch [$inst getOrient] {
      R0 { return S } MX { return N } R90 { return E } MXR90 { return W }
   }
   error "Unexpected pad orientation [$inst getOrient] of [$inst getName]"
}

# Rectangle in pad coordinates (u = along the edge from the pad's lower/left
# corner, d = depth from the die edge), in um -> die coordinates in dbu
proc ps_rect {inst u0 u1 d0 d1} {
   set bb [$inst getBBox]
   set k $::ps_dbu
   set u0 [expr {round($u0*$k)}]; set u1 [expr {round($u1*$k)}]
   set d0 [expr {round($d0*$k)}]; set d1 [expr {round($d1*$k)}]
   switch [ps_side $inst] {
      S { return [list [expr {[$bb xMin]+$u0}] [expr {[$bb yMin]+$d0}] [expr {[$bb xMin]+$u1}] [expr {[$bb yMin]+$d1}]] }
      N { return [list [expr {[$bb xMin]+$u0}] [expr {[$bb yMax]-$d1}] [expr {[$bb xMin]+$u1}] [expr {[$bb yMax]-$d0}]] }
      E { return [list [expr {[$bb xMax]-$d1}] [expr {[$bb yMin]+$u0}] [expr {[$bb xMax]-$d0}] [expr {[$bb yMin]+$u1}]] }
      W { return [list [expr {[$bb xMin]+$d0}] [expr {[$bb yMin]+$u0}] [expr {[$bb xMin]+$d1}] [expr {[$bb yMin]+$u1}]] }
   }
}

# Depth range {d0 d1} (um) of a pin of the pad master on TopMetal1 (the band
# closest to the core). The LEF describes the pad in R0, where y = depth.
proc ps_pin_depth {master pin} {
   set best {}
   foreach mp [[$master findMTerm $pin] getMPins] {
      foreach box [$mp getGeometry] {
         if {[$box getTechLayer] ne $::ps_tm1} continue
         set d [list [expr {[$box yMin]/double($::ps_dbu)}] [expr {[$box yMax]/double($::ps_dbu)}]]
         if {$best eq "" || [lindex $d 1] > [lindex $best 1]} { set best $d }
      }
   }
   if {$best eq ""} { error "[$master getName]/$pin has no TopMetal1 shape" }
   return $best
}

# Does the pin of the pad master have a shape on this layer within the depth
# range {d0 d1} (um)? Then a strap on that layer connects by overlap alone.
proc ps_pin_on_layer {master pin layer d0 d1} {
   foreach mp [[$master findMTerm $pin] getMPins] {
      foreach box [$mp getGeometry] {
         if {[$box getTechLayer] ne $layer} continue
         set b0 [expr {[$box yMin]/double($::ps_dbu)}]
         set b1 [expr {[$box yMax]/double($::ps_dbu)}]
         if {$b0 < $d1 && $b1 > $d0} { return 1 }
      }
   }
   return 0
}

# Core ring of a net on the side of a pad: {layer d0 d1} (depth in um from
# the outer edge of the pad)
proc ps_ring {net inst} {
   set side [ps_side $inst]
   set bb  [$inst getBBox]
   set dx0 [$bb xMin]; set dy0 [$bb yMin]
   set dx1 [$bb xMax]; set dy1 [$bb yMax]
   set cx [expr {([$::ps_die xMin]+[$::ps_die xMax])/2}]
   set cy [expr {([$::ps_die yMin]+[$::ps_die yMax])/2}]
   foreach sw [$net getSWires] {
      foreach b [$sw getWires] {
         if {[$b isVia] || [$b getWireShapeType] ne "RING"} continue
         set horiz [expr {[$b getDX] > [$b getDY]}]
         set k [expr {double($::ps_dbu)}]
         switch $side {
            S { if {$horiz && [$b yMax] < $cy} { return [list [$b getTechLayer] [expr {([$b yMin]-$dy0)/$k}] [expr {([$b yMax]-$dy0)/$k}]] } }
            N { if {$horiz && [$b yMin] > $cy} { return [list [$b getTechLayer] [expr {($dy1-[$b yMax])/$k}] [expr {($dy1-[$b yMin])/$k}]] } }
            W { if {!$horiz && [$b xMax] < $cx} { return [list [$b getTechLayer] [expr {([$b xMin]-$dx0)/$k}] [expr {([$b xMax]-$dx0)/$k}]] } }
            E { if {!$horiz && [$b xMin] > $cx} { return [list [$b getTechLayer] [expr {($dx1-[$b xMax])/$k}] [expr {($dx1-[$b xMin])/$k}]] } }
         }
      }
   }
   error "No core ring of [$net getName] on side $side"
}

# Does a rectangle (dbu) on a layer come closer than strap_space to a wire of
# another supply net?
proc ps_conflict {layer rect other_net} {
   set s [expr {round($::strap_space * $::ps_dbu)}]
   lassign $rect x0 y0 x1 y1
   foreach sw [$other_net getSWires] {
      foreach b [$sw getWires] {
         if {[$b isVia] || [$b getTechLayer] ne $layer} continue
         if {[$b xMin] < $x1+$s && [$b xMax] > $x0-$s && [$b yMin] < $y1+$s && [$b yMax] > $y0-$s} { return 1 }
      }
   }
   return 0
}

# TopVia2 of a net that already exist near a rectangle (dbu): their boxes
# (landing pads), grown by a small margin. A new via whose box touches one of
# them is left out: two via arrays on top of each other merge into wrong
# shapes (DRC TV2.a width, TV2.b spacing). The margin keeps the cut spacing:
# landing pads 1.9 um apart -> cuts 1.0 um apart, rule 1.06 um.
proc ps_existing_vias {net rect} {
   lassign $rect x0 y0 x1 y1
   set m [expr {round(0.1 * $::ps_dbu)}]
   set boxes {}
   foreach sw [$net getSWires] {
      foreach b [$sw getWires] {
         if {![$b isVia]} continue
         set v [$b getTechVia]
         if {$v eq "NULL"} { set v [$b getBlockVia] }
         if {$v eq "NULL" || [$v getBottomLayer] ne $::ps_tm1 || [$v getTopLayer] ne $::ps_tm2} continue
         if {[$b xMax] < $x0 || [$b xMin] > $x1 || [$b yMax] < $y0 || [$b yMin] > $y1} continue
         lappend boxes [list [expr {[$b xMin]-$m}] [expr {[$b yMin]-$m}] \
                             [expr {[$b xMax]+$m}] [expr {[$b yMax]+$m}]]
      }
   }
   return $boxes
}

# Array of TopVia2 (TopMetal1 <-> TopMetal2) inside a rectangle (dbu),
# leaving out the places where the net already has a TopVia2
proc ps_vias {swire rect net} {
   lassign $rect x0 y0 x1 y1
   set p [expr {round($::via_pitch * $::ps_dbu)}]
   set h [expr {round($::via_half  * $::ps_dbu)}]
   set existing [ps_existing_vias $net $rect]
   set n 0
   for {set x [expr {$x0+$h}]} {$x <= $x1-$h} {incr x $p} {
      for {set y [expr {$y0+$h}]} {$y <= $y1-$h} {incr y $p} {
         set free 1
         foreach e $existing {
            lassign $e ex0 ey0 ex1 ey1
            if {$x-$h < $ex1 && $x+$h > $ex0 && $y-$h < $ey1 && $y+$h > $ey0} { set free 0; break }
         }
         if {!$free} continue
         odb::dbSBox_create $swire $::ps_via $x $y STRIPE
         incr n
      }
   }
   return $n
}

# -----------------------------------------------------------------------------
# One strap per VDD/VSS pad
#   Layer choice: the strap must not cross metal of the other net on its own
#   layer:
#   - between the pin and the core ring lies the other net's pad rail on
#     TopMetal1 (for vdd: the vss band)        -> TopMetal1 not allowed
#   - the target ring is the inner one, the other ring lies in between, on
#     the ring layer of this side              -> ring layer not allowed
#   A via array is added where the strap changes layer: at the ring (if the
#   ring is on the other layer) and at the pad, but only if the pad has no
#   pin shape on the strap layer there. The IHP power pads have their rail
#   on TopMetal1 and TopMetal2 (with their own TopVia2 in between): a
#   TopMetal2 strap simply overlaps it. Our own vias on top of the pad's
#   vias merged into wrong shapes (DRC TV2.a / TV2.b).
# -----------------------------------------------------------------------------

set ps_count 0
foreach inst [$ps_block getInsts] {
   switch [[$inst getMaster] getName] {
      sg13g2_IOPadVdd { set pin vdd; set other_pin vss; set net_name VDD; set other_name VSS }
      sg13g2_IOPadVss { set pin vss; set other_pin vdd; set net_name VSS; set other_name VDD }
      default continue
   }
   set master    [$inst getMaster]
   set side      [ps_side $inst]
   set net       [$ps_block findNet $net_name]
   set other_net [$ps_block findNet $other_name]
   lassign [ps_pin_depth $master $pin]       pin_d0 pin_d1
   lassign [ps_pin_depth $master $other_pin] oth_d0 oth_d1
   lassign [ps_ring $net $inst]              ring_layer ring_d0 ring_d1
   lassign [ps_ring $other_net $inst]        oring_layer oring_d0 oring_d1

   set allowed {}
   foreach layer [list $ps_tm1 $ps_tm2] {
      if {$layer eq $ps_tm1 && $oth_d0 > $pin_d1} continue
      if {$layer eq $ring_layer && $oring_d0 < $ring_d0} continue
      lappend allowed $layer
   }
   if {$allowed eq ""} { error "[$inst getName]: no layer for the strap" }
   set layer [lindex $allowed 0]

   # Position along the pad: the first place without metal of the other net
   # (stripes end at the core ring and may run right behind the pad)
   set pad_w [expr {[$master getWidth] / double($ps_dbu)}]
   set found 0
   for {set u 5.0} {$u + $strap_width <= $pad_w - 5.0} {set u [expr {$u + 1.0}]} {
      set rect [ps_rect $inst $u [expr {$u+$strap_width}] $pin_d0 $ring_d1]
      if {![ps_conflict $layer $rect $other_net]} { set found 1; break }
   }
   if {!$found} { error "[$inst getName]: no free place for the strap" }

   set sw [odb::dbSWire_create $net ROUTED]
   odb::dbSBox_create $sw $layer {*}$rect STRIPE
   set nv 0
   if {$layer ne $ps_tm1 && ![ps_pin_on_layer $master $pin $layer $pin_d0 $pin_d1]} {
      incr nv [ps_vias $sw [ps_rect $inst $u [expr {$u+$strap_width}] $pin_d0 $pin_d1] $net]
   }
   if {$layer ne $ring_layer} {
      incr nv [ps_vias $sw [ps_rect $inst $u [expr {$u+$strap_width}] $ring_d0 $ring_d1] $net]
   }
   puts [format "Strap %-12s %s side %s: %s, depth %.1f-%.1f um, %d vias" \
      [$inst getName] $net_name $side [$layer getName] $pin_d0 $ring_d1 $nv]
   incr ps_count
}

# Check: every VDD/VSS pad has its strap
set ps_pads 0
foreach inst [$ps_block getInsts] {
   if {[[$inst getMaster] getName] in {sg13g2_IOPadVdd sg13g2_IOPadVss}} { incr ps_pads }
}
if {$ps_count != $ps_pads || $ps_pads == 0} {
   error "Pad straps: $ps_count straps for $ps_pads VDD/VSS pads"
}
puts "Pad straps: $ps_count (one per VDD/VSS pad)"
