# =============================================================================
# Picture of a GDS file (KLayout), with the layer colours of the PDK
#
# Called by run.sh (./run.sh gds, last step). Standalone:
#   klayout -zz -r kl_image.py -rd gds=chip.gds -rd lyp=sg13g2.lyp -rd out=chip.png
#
# All hierarchy levels are drawn (the inside of every cell), on a white
# background, without texts. Optional: -rd size=<pixels> (default 1600).
# =============================================================================

import sys
import pya

for name in ("gds", "lyp", "out"):
    if name not in globals():
        print(f"Missing argument: -rd {name}=...")
        sys.exit(1)
pixels = int(globals().get("size", 1600))

view = pya.LayoutView()
view.load_layout(gds, True)
view.load_layer_props(lyp)
view.max_hier()
view.set_config("background-color", "#ffffff")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
view.zoom_fit()
view.save_image(out, pixels, pixels)
print(f"Written: {out}")
