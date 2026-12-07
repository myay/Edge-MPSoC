#!/usr/bin/env bash
# =============================================================================
# Install the OSS CAD Suite (Yosys + slang plugin, OpenSTA, ...) on Linux x64
#
# Usage: ./install_oss_cad_suite.sh [release]
#   no argument  -> latest release
#   2026-12-06   -> a specific release (recommended for reproducible courses)
#
# Installs into   $PREFIX/oss-cad-suite-<release>   (default PREFIX: /opt)
# and points the link $PREFIX/oss-cad-suite to it, so several versions can
# coexist. Uses sudo only if $PREFIX is not writable.
#
# Activate afterwards in each terminal:
#   source /opt/oss-cad-suite/environment
# =============================================================================

set -euo pipefail

REPO="YosysHQ/oss-cad-suite-build"
PREFIX="${PREFIX:-/opt}"
RELEASE="${1:-latest}"

for cmd in curl tar; do
   command -v "$cmd" >/dev/null || { echo "Missing tool: $cmd (sudo apt install $cmd)"; exit 1; }
done

# Use sudo only where needed
SUDO=""
if [ ! -w "$PREFIX" ]; then
   SUDO="sudo"
fi

# -----------------------------------------------------------------------------
# Resolve release and download URL
# -----------------------------------------------------------------------------

if [ "$RELEASE" = "latest" ]; then
   RELEASE="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
              | grep -m1 '"tag_name"' | cut -d'"' -f4)"
fi

FILE="oss-cad-suite-linux-x64-${RELEASE//-/}.tgz"
URL="https://github.com/${REPO}/releases/download/${RELEASE}/${FILE}"
DEST="${PREFIX}/oss-cad-suite-${RELEASE}"
LINK="${PREFIX}/oss-cad-suite"

echo "========================================================"
echo " Installing OSS CAD Suite"
echo "   Release:  ${RELEASE}"
echo "   From:     ${URL}"
echo "   To:       ${DEST}"
echo "   Link:     ${LINK}"
echo "========================================================"

if [ -e "$DEST" ]; then
   echo "Already installed: ${DEST} (delete it to reinstall)"
else
   TMP="$(mktemp -d)"
   trap 'rm -rf "$TMP"' EXIT

   curl -fL --progress-bar -o "${TMP}/${FILE}" "$URL"

   # The archive contains the folder "oss-cad-suite"; rename it to the versioned name
   tar -xzf "${TMP}/${FILE}" -C "$TMP"
   $SUDO mv "${TMP}/oss-cad-suite" "$DEST"
fi

$SUDO ln -sfn "$DEST" "$LINK"

# -----------------------------------------------------------------------------
# Check
# -----------------------------------------------------------------------------

echo
"${LINK}/bin/yosys" -V
if "${LINK}/bin/yosys" -q -m slang -p "help read_slang" >/dev/null 2>&1; then
   echo "slang plugin: OK"
else
   echo "slang plugin: NOT FOUND"
   exit 1
fi

echo
echo "Done. Activate in each new terminal with:"
echo "   source ${LINK}/environment"
