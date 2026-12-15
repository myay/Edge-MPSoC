# =============================================================================
# Stage 10 (gds), step 4: fill (KLayout, with the PDK fill scripts)
#
# Called by run.sh (./run.sh gds), in KLayout batch mode with the layout as
# the active file:
#   klayout -n sg13g2 -zz -r kl_fill.py -rd pdk_dir=.../ihp-sg13g2 \
#           -rd output_file=<top>.gds <top>_seal.gds
#
# Runs the three fill scripts of the PDK (libs.tech/klayout/tech/macros),
# like the PDK's own filler.py:
#   sg13g2_filler_ActGatP.lym   Activ and GatPoly (transistor layers)
#   sg13g2_filler_Metal.lym     Metal1 ... Metal5
#   sg13g2_filler_TopMetal.lym  TopMetal1, TopMetal2
# with one change for the metal fill. Its distance between fill squares is
# 1.5 um (Metal1/2) or 2.0 um (Metal3-5) by default; in the KLayout GUI the
# script asks for it, in batch mode it takes the default. Our dense core
# needs more fill on Metal2 and Metal3 (DRC M2Fil.h / M3Fil.h: at least 25 %
# metal in every 800 x 800 um window), but not too much on Metal4/5 (M4.k /
# M5.k: at most 60 % for the whole chip). So:
#   distance  Metal1 1.5, Metal2 0.42, Metal3 0.42, Metal4 1.0, Metal5 2.0 um
#             (0.42 um is the minimum of the rules M2Fil.b ... M5Fil.b)
#   Metal2/3: the small 1 x 1 um squares are placed with "auto_origin": the
#             fill grid is aligned to every gap separately, so more squares
#             fit between the wires
# The fill rules themselves (shapes, distance to wires) are the PDK's.
# =============================================================================

import os
import re
import sys
import time
import pya

for name in ("pdk_dir", "output_file"):
    if name not in globals():
        print(f"Missing argument: -rd {name}=...")
        sys.exit(1)

macros = os.path.join(pdk_dir, "libs.tech", "klayout", "tech", "macros")
DISTANCES = {1: 1.5, 2: 0.42, 3: 0.42, 4: 1.0, 5: 2.0}
AUTO_ORIGIN = (2, 3)


def macro_text(part):
    """DRC script text of a PDK fill macro (.lym is XML)."""
    with open(os.path.join(macros, f"sg13g2_filler_{part}.lym")) as f:
        text = re.search(r"<text>(.*)</text>", f.read(), re.S).group(1)
    for esc, char in (("&lt;", "<"), ("&gt;", ">"), ("&quot;", '"'),
                      ("&apos;", "'"), ("&amp;", "&")):
        text = text.replace(esc, char)
    return text


def metal_text():
    """Metal fill script with our distances and auto_origin."""
    text = macro_text("Metal")
    for layer, dist in DISTANCES.items():
        text, n = re.subn(rf"'distance_m{layer}' => [0-9.]+",
                          f"'distance_m{layer}' => {dist}", text)
        if n != 1:
            raise RuntimeError(f"PDK fill script changed: distance_m{layer} not found")
    for layer in AUTO_ORIGIN:
        call = (f"M{layer}Fil_left.fill(pattern_m{layer}_s, "
                f"hstep(width_m{layer}_s + distance_m{layer}_s), "
                f"vstep(height_m{layer}_s + distance_m{layer}_s))")
        if call not in text:
            raise RuntimeError(f"PDK fill script changed: Metal{layer} fill call not found")
        text = text.replace(call, call[:-1] + ", auto_origin)")
    return text


for part in ("ActGatP", "Metal", "TopMetal"):
    start = time.time()
    print(f"Start filling {part}", flush=True)
    macro = pya.Macro()
    macro.interpreter = pya.Macro.DSLInterpreter
    macro.dsl_interpreter = "drc-dsl"
    macro.text = metal_text() if part == "Metal" else macro_text(part)
    macro.run()
    print(f"Done {part}: {time.time() - start:.0f} s", flush=True)

pya.CellView.active().layout().write(output_file)
print(f"Written: {output_file}")
