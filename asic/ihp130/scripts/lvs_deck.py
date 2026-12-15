#!/usr/bin/env python3
# =============================================================================
# LVS: copy of the PDK rule deck with the hard macros as black boxes
#
# Called by run.sh (./run.sh lvs). Standalone:
#   python3 lvs_deck.py <PDK sg13g2.lvs> <output .lvs>
#
# KLayout compares a cell only when all cells inside it match. The IHP pad
# cells (their ESD clamps, diodes, level shifter) and some building blocks
# inside the SRAM macros do not match their own CDL netlists with the KLayout
# rule deck of the PDK. Then the pads, the SRAMs and therefore the whole chip
# are "skipped", and LVS says nothing about our own layout.
#
# These cells are verified by IHP as finished blocks; for our chip what
# matters is how they are connected. So they become black boxes
# (blank_circuit): both sides keep only their pins, the comparison checks the
# connections to them, not their inside. Our standard cells and all wiring
# are still compared down to the transistors.
#
# The copy differs from the PDK deck in two places only:
#   - the "# %include rule_decks/..." lines point to the PDK folder
#     (absolute paths), so the copy can live in build/lvs/
#   - the black box code (BLACK_BOX_CODE below), after the alignment of the
#     two netlists and before their simplification and the comparison:
#     black boxes with their pin names kept, pad ring corners and fillers
#     flattened (only rails), substrate ties of seal ring and pad ring
#     removed, duplicate pad pins merged, unused SRAM pins removed from the
#     reference
# Only the Python standard library is used.
# =============================================================================

import os
import sys


# Ruby code inserted into the deck. Netlist names: the layout keeps the cell
# names (sg13g2_IOPadIn), the reference (SPICE reader) has them in upper case
# (SG13G2_IOPADIN); patterns are case-sensitive, so both forms are given.
BLACK_BOX_CODE = r"""
  #=== BLACK BOXES (added by the flow, scripts/lvs_deck.py) ===
  logger.info('Black boxes: IHP pads, SRAM macros; pad ring corners and fillers flattened')
  bb = /^(sg13g2_iopad|rm_ihpsg13_)/i

  # 1. Pin names of the black boxes (layout), from their nets: blank_circuit
  #    deletes the nets inside, and the pins would lose their names
  saved = {}
  netlist.each_circuit do |c|
    next unless c.name =~ bb
    names = {}
    c.each_pin do |p|
      n = c.net_for_pin(p.id)
      names[p.id] = n.name if n && n.name && !n.name.empty?
    end
    saved[c.name] = names
  end

  # 2. Pad ring corners and fillers: only supply rails, no devices in the
  #    reference: flattened, their rails become part of the supply rings
  [netlist, schematic].each do |nl|
    ["sg13g2_Corner", "SG13G2_CORNER", "sg13g2_Filler*", "SG13G2_FILLER*"].each { |n| nl.flatten_circuit(n) }
  end

  # 3. Substrate ties on the chip level (layout): the seal ring and the
  #    guard rings of the pad ring (corners, fillers) touch the substrate.
  #    The deck extracts them as tap devices (ptap1), which keeps e.g. IOVSS
  #    and VSS apart (they only meet through the substrate). They are not in
  #    the netlist of OpenROAD (the seal ring is added in the gds stage), so
  #    they are removed on the chip level only; cells keep theirs
  netlist.each_circuit.to_a.each do |c|
    next unless c.each_ref.to_a.empty?
    taps = c.each_device.to_a.select { |d| d.device_class.name =~ /^[np]tap1$/i }
    taps.each { |d| c.remove_device(d) }
    logger.info("Chip level #{c.name}: #{taps.size} substrate ties (seal ring, pad ring) removed") if taps.size > 0
  end

  # 4. Black boxes: content removed on both sides, pins kept
  ["sg13g2_IOPad*", "SG13G2_IOPAD*", "RM_IHPSG13_*", "RSC_IHPSG13_*"].each { |n| blank_circuit(n) }

  # 5. Pin names back (layout)
  saved.each do |cn, names|
    c = netlist.circuit_by_name(cn)
    next unless c
    names.each { |pid, nm| c.rename_pin(pid, nm) }
  end

  # 6. Pads (layout): a supply rail reaches the pad edge more than once, so
  #    the pin is there more than once; pins on the same net in every
  #    instance become one (preferably the one with a label name)
  netlist.each_circuit.to_a.each do |c|
    next unless c.name =~ /^sg13g2_iopad/i
    refs = c.each_ref.to_a
    next if refs.empty?
    groups = {}
    c.each_pin do |p|
      key = refs.collect { |r| n = r.net_for_pin(p.id); n ? "#{r.circuit.name}/#{n.expanded_name}" : nil }
      next if key.include?(nil)
      (groups[key] ||= []) << p
    end
    dups = []
    groups.each_value do |pins|
      next if pins.size < 2
      keep = pins.find { |p| p.name.to_s =~ /^[a-z0-9_]+$/i } || pins.first
      pins.each { |p| dups << p.id unless p.id == keep.id }
    end
    dups.each do |pid|
      refs.each { |r| r.disconnect_pin(pid) }
      c.remove_pin(pid)
    end
    logger.info("Black box #{c.name}: #{dups.size} duplicate pins removed") if dups.size > 0
  end

  # 7. Black boxes (reference): pins not connected in any instance (unused
  #    SRAM outputs) have no counterpart in the layout, nothing is wired there
  schematic.each_circuit.to_a.each do |c|
    next unless c.name =~ bb
    refs = c.each_ref.to_a
    next if refs.empty?
    drop = []
    c.each_pin do |p|
      alone = refs.all? do |r|
        n = r.net_for_pin(p.id)
        n.nil? || (n.subcircuit_pin_count + n.terminal_count + n.pin_count) <= 1
      end
      drop << p.id if alone
    end
    drop.each do |pid|
      refs.each { |r| r.disconnect_pin(pid) }
      c.remove_pin(pid)
    end
    logger.info("Black box #{c.name}: #{drop.size} unconnected pins removed (reference)") if drop.size > 0
  end

  # 8. SRAM building blocks no longer used after blanking: removed
  [netlist, schematic].each do |nl|
    nl.each_circuit.to_a.each do |c|
      nl.remove(c) if c.name =~ /^rsc_ihpsg13_/i && c.each_ref.to_a.empty?
    end
  end
"""

if len(sys.argv) != 3:
    print("Usage: lvs_deck.py <PDK sg13g2.lvs> <output .lvs>")
    sys.exit(1)
src, dst = sys.argv[1], sys.argv[2]
pdk_dir = os.path.dirname(os.path.abspath(src))

with open(src) as f:
    text = f.read()

# 1. Includes relative to the PDK deck -> absolute
n_inc = text.count("# %include rule_decks/")
if n_inc == 0:
    sys.exit("PDK LVS deck changed: no '# %include rule_decks/' found")
text = text.replace("# %include rule_decks/", f"# %include {pdk_dir}/rule_decks/")

# 2. Black boxes before the netlist options (after "align")
anchor = "  #=== NETLIST OPTIONS ==="
if text.count(anchor) != 1:
    sys.exit(f"PDK LVS deck changed: '{anchor.strip()}' not found once")
text = text.replace(anchor, BLACK_BOX_CODE + "\n" + anchor)
with open(dst, "w") as f:
    f.write(text)
print(f"Written: {dst} ({n_inc} includes, black boxes added)")
