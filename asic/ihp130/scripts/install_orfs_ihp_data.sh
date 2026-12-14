#!/usr/bin/env bash
# =============================================================================
# Install IHP SG13G2 technology data from OpenROAD-flow-scripts (ORFS)
#
# Usage: ./install_orfs_ihp_data.sh [commit]
#   no argument  -> the pinned commit below (reproducible results)
#   <commit>     -> any commit hash of The-OpenROAD-Project/OpenROAD-flow-scripts
#
# Installs into   $PDK_ROOT/ORFS-ihp-sg13g2-<commit[0:8]>   (default PDK_ROOT: /opt/pdks)
# and points the link $PDK_ROOT/ORFS-ihp-sg13g2 to it.
# Uses sudo only if $PDK_ROOT is not writable.
#
# The IHP open PDK has no parasitic extraction data for OpenROAD. ORFS
# maintains it for its IHP platform. Licences: see LICENSE_BUILD_RUN_SCRIPTS
# (ORFS scripts) and the platform Readme.md (IHP PDK, Apache 2.0); both are
# downloaded too.
#   IHP_rcx_patterns.rules  extraction rules for OpenRCX (stage final): resistance
#                           and capacitance of every wire from its width,
#                           spacing and neighbours
#   setRC.tcl               resistance / capacitance per um for every metal
#                           layer and via, calibrated against the extraction;
#                           used to estimate the wires before routing (stages
#                           place ... grt)
#   lef/bondpad_70x70.lef   bond pad (70 x 70 um of stacked metal, where the
#   gds/bondpad_70x70.gds   bond wire lands): the IHP pad cells have none,
#                           one is placed in front of every pad (stage floorplan,
#                           layout in stage gds)
# Only these files are downloaded (sparse checkout, no history). An existing
# install with missing files (older version of this script) is replaced.
# =============================================================================

set -euo pipefail

REPO="https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts.git"
PINNED_COMMIT="4106cd30ffc33f2bd89ecbbbb95437864e625f5d"   # master, 2026-12-13

PDK_ROOT="${PDK_ROOT:-/opt/pdks}"
COMMIT="${1:-$PINNED_COMMIT}"

PLATFORM="flow/platforms/ihp-sg13g2"
SPARSE_PATHS=(
   LICENSE_BUILD_RUN_SCRIPTS
   "${PLATFORM}/Readme.md"
   "${PLATFORM}/IHP_rcx_patterns.rules"
   "${PLATFORM}/setRC.tcl"
   "${PLATFORM}/lef/bondpad_70x70.lef"
   "${PLATFORM}/gds/bondpad_70x70.gds"
)

command -v git >/dev/null || { echo "Missing tool: git (sudo apt install git)"; exit 1; }

# Use sudo only where needed
SUDO=""
if [ ! -d "$PDK_ROOT" ]; then
   mkdir -p "$PDK_ROOT" 2>/dev/null || { sudo mkdir -p "$PDK_ROOT"; }
fi
if [ ! -w "$PDK_ROOT" ]; then
   SUDO="sudo"
fi

DEST="${PDK_ROOT}/ORFS-ihp-sg13g2-${COMMIT:0:8}"
LINK="${PDK_ROOT}/ORFS-ihp-sg13g2"

echo "========================================================"
echo " Installing IHP SG13G2 data from OpenROAD-flow-scripts"
echo "   Commit:   ${COMMIT}"
echo "   To:       ${DEST}"
echo "   Link:     ${LINK}"
echo "========================================================"

# Complete install: every file of the list is there
complete=1
for f in "${SPARSE_PATHS[@]}"; do
   [ -e "${DEST}/${f}" ] || complete=0
done

if [ -e "$DEST" ] && [ "$complete" = 1 ]; then
   echo "Already installed: ${DEST} (delete it to reinstall)"
else
   if [ -e "$DEST" ]; then
      echo "Incomplete install (files missing): replacing ${DEST}"
      $SUDO rm -rf "$DEST"
   fi
   TMP="$(mktemp -d)"
   trap 'rm -rf "$TMP"' EXIT

   # Fetch only the pinned commit (no history) and only the needed files
   git -C "$TMP" init -q
   git -C "$TMP" remote add origin "$REPO"
   git -C "$TMP" sparse-checkout set --no-cone "${SPARSE_PATHS[@]}"
   git -C "$TMP" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
   git -C "$TMP" checkout -q FETCH_HEAD
   rm -rf "$TMP/.git"

   chmod 755 "$TMP"   # mktemp creates it private; make it readable for all users
   $SUDO mv "$TMP" "$DEST"
   trap - EXIT
fi

$SUDO ln -sfn "$DEST" "$LINK"

# -----------------------------------------------------------------------------
# Check
# -----------------------------------------------------------------------------

echo
for f in "${SPARSE_PATHS[@]}"; do
   if [ -f "${LINK}/${f}" ]; then
      echo "OK:        ${LINK}/${f}"
   else
      echo "NOT FOUND: ${LINK}/${f}"
      exit 1
   fi
done

echo
echo "Done. The flow finds the files through PDK_ROOT:"
echo "   export PDK_ROOT=${PDK_ROOT}"
