#!/usr/bin/env bash
# =============================================================================
# Install the IHP SG13G2 open-source PDK (130 nm) for the digital flow
#
# Usage: ./install_ihp_pdk.sh [commit]
#   no argument  -> the pinned commit below (reproducible results)
#   <commit>     -> any commit hash of IHP-GmbH/IHP-Open-PDK
#
# Installs into   $PDK_ROOT/IHP-Open-PDK-<commit[0:8]>   (default PDK_ROOT: /opt/pdks)
# and points the link $PDK_ROOT/IHP-Open-PDK to it.
# Uses sudo only if $PDK_ROOT is not writable.
#
# Only the parts needed for the digital flow are downloaded (sparse checkout):
#   libs.ref    standard cells, SRAM macros, IO cells (lib, lef, gds, verilog)
#   libs.tech   OpenROAD and KLayout setup files
# =============================================================================

set -euo pipefail

REPO="https://github.com/IHP-GmbH/IHP-Open-PDK.git"
PINNED_COMMIT="e73adb4045731ddec21634146d536380057f6a26"   # main, 2026-11-10

PDK_ROOT="${PDK_ROOT:-/opt/pdks}"
COMMIT="${1:-$PINNED_COMMIT}"

SPARSE_PATHS=(
   ihp-sg13g2/libs.ref/sg13g2_stdcell
   ihp-sg13g2/libs.ref/sg13g2_sram
   ihp-sg13g2/libs.ref/sg13g2_io
   ihp-sg13g2/libs.tech/openroad
   ihp-sg13g2/libs.tech/klayout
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

DEST="${PDK_ROOT}/IHP-Open-PDK-${COMMIT:0:8}"
LINK="${PDK_ROOT}/IHP-Open-PDK"
LIB="${LINK}/ihp-sg13g2/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p20V_25C.lib"

echo "========================================================"
echo " Installing IHP SG13G2 PDK"
echo "   Commit:   ${COMMIT}"
echo "   To:       ${DEST}"
echo "   Link:     ${LINK}"
echo "========================================================"

if [ -e "$DEST" ]; then
   echo "Already installed: ${DEST} (delete it to reinstall)"
else
   TMP="$(mktemp -d)"
   trap 'rm -rf "$TMP"' EXIT

   # Fetch only the pinned commit (no history) and only the needed folders
   git -C "$TMP" init -q
   git -C "$TMP" remote add origin "$REPO"
   git -C "$TMP" sparse-checkout set --no-cone "${SPARSE_PATHS[@]}"
   git -C "$TMP" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
   git -C "$TMP" checkout -q FETCH_HEAD

   chmod 755 "$TMP"   # mktemp creates it private; make it readable for all users
   $SUDO mv "$TMP" "$DEST"
   trap - EXIT
fi

$SUDO ln -sfn "$DEST" "$LINK"

# -----------------------------------------------------------------------------
# Check
# -----------------------------------------------------------------------------

echo
if [ -f "$LIB" ]; then
   echo "Standard cell liberty: OK"
   echo "   ${LIB}"
else
   echo "Standard cell liberty: NOT FOUND (${LIB})"
   exit 1
fi
du -sh "$DEST" | awk '{print "Installed size: " $1}'

echo
echo "Done. Set for the flow:"
echo "   export PDK_ROOT=${PDK_ROOT}"
