#!/usr/bin/env bash
# =============================================================================
# Open a layout of the GDS stage in KLayout, with the IHP layer colours
#
# Usage: scripts/open_gds.sh [what]
#   no argument -> build/gds/<top>.gds         final layout (with fill)
#   merged      -> build/gds/<top>_merged.gds  after the merge (no seal ring, no fill)
#   seal        -> build/gds/<top>_seal.gds    with seal ring, no fill
#   <file>      -> any GDS file
#
# DRC markers are loaded too, if there are any: <file without .gds>_drc.lyrdb
# next to the file (report folder) or build/drc/<top>_<top>_full.lyrdb
# (shown in Tools -> Marker Browser).
#
# <top> is chip_top (PADS=1, default) or soc (PADS=0).
# KLayout first shows only the top level (cells as boxes): press '*'
# (Display -> Full Hierarchy) to see everything inside the cells.
#
# Optional environment variables (same as run.sh):
#   PDK_ROOT   PDK install directory   (default: /opt/pdks)
#   BUILD_DIR  output directory        (default: <flow dir>/build)
#   KLAYOUT    KLayout executable      (default: klayout)
#   PADS       1: chip_top, 0: core    (default: 1)
#   TOP        core top-level module   (default: soc)
# =============================================================================

set -euo pipefail

FLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/opt/pdks}"
BUILD_DIR="${BUILD_DIR:-${FLOW_DIR}/build}"
KLAYOUT="${KLAYOUT:-klayout}"
CELL="chip_top"
[ "${PADS:-1}" = 0 ] && CELL="${TOP:-soc}"

case "${1:-final}" in
   final)  FILE="${BUILD_DIR}/gds/${CELL}.gds" ;;
   merged) FILE="${BUILD_DIR}/gds/${CELL}_merged.gds" ;;
   seal)   FILE="${BUILD_DIR}/gds/${CELL}_seal.gds" ;;
   *)      FILE="$1" ;;
esac

if [ ! -f "$FILE" ]; then
   echo "File not found: ${FILE} (run ./run.sh gds first)"
   exit 1
fi

KL="${PDK_ROOT}/IHP-Open-PDK/ihp-sg13g2/libs.tech/klayout"
if [ ! -d "$KL" ]; then
   echo "PDK KLayout setup not found: ${KL} (set PDK_ROOT)"
   exit 1
fi
command -v "$KLAYOUT" >/dev/null || { echo "KLayout not found: ${KLAYOUT} (scripts/install_klayout.sh)"; exit 1; }

# DRC markers for this layout, if any
MARKERS=()
for db in "${FILE%.gds}_drc.lyrdb" "${BUILD_DIR}/drc/${CELL}_${CELL}_full.lyrdb"; do
   if [ -f "$db" ] && [ "${1:-final}" = final -o "$db" = "${FILE%.gds}_drc.lyrdb" ]; then
      MARKERS=(-m "$db"); echo "DRC markers: ${db}"; break
   fi
done

echo "Opening ${FILE}"
echo "Tip: press '*' to show the full hierarchy."

# KLAYOUT_PATH: KLayout finds the PDK technology (sg13g2: layer names and
# colours) and its PCell library there; -n sg13g2 selects the technology
KLAYOUT_PATH="${KL}:${KL}/tech" exec "$KLAYOUT" -n sg13g2 "$FILE" "${MARKERS[@]}"
