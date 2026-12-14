#!/usr/bin/env bash
# =============================================================================
# Install KLayout on Ubuntu (layout viewer, GDS merge, DRC and LVS)
#
# Usage: ./install_klayout.sh [version]
#   no argument  -> the pinned version below (the version the IHP PDK tests
#                   its DRC / LVS rule decks with: versions.txt in the PDK)
#   <version>    -> a specific release, e.g. 0.30.6
#                   (no checksum check: only the pinned version has one)
#
# Installs two things:
#   1. the KLayout program (/usr/bin/klayout), from the prebuilt .deb package
#      of klayout.org, one per Ubuntu version. apt installs the required
#      system libraries (Qt, Ruby, Python). Needs sudo.
#   2. a Python environment with the klayout Python package of the same
#      version and the packages the PDK DRC / LVS scripts need (run_drc.py,
#      run_lvs.py: docopt, pandas, pyyaml, gdstk, tqdm, termcolor).
#      Installed into $PREFIX/klayout-venv-<version> (default PREFIX: /opt),
#      with the link $PREFIX/klayout-venv; uses sudo only if $PREFIX is not
#      writable. The flow (run.sh) uses $PREFIX/klayout-venv/bin/python.
# =============================================================================

set -euo pipefail

URL="https://www.klayout.org/downloads"
PINNED_VERSION="0.30.5"
# MD5 checksums of the pinned packages, from https://www.klayout.de/build.html
declare -A PINNED_MD5=(
   [22.04]="fe1320283c0fe717db27c080afcccc53"
   [24.04]="c63629bdebe20261c2cfaaa0827c6ab8"
)
PY_PACKAGES=(docopt pandas pyyaml gdstk tqdm termcolor)

VERSION="${1:-$PINNED_VERSION}"
PREFIX="${PREFIX:-/opt}"

for tool in curl md5sum python3; do
   command -v "$tool" >/dev/null || { echo "Missing tool: $tool (sudo apt install $tool)"; exit 1; }
done

# Ubuntu version decides which package to take.
# Read in a subshell: /etc/os-release defines its own VERSION variable,
# which would overwrite ours.
OS_ID="$(. /etc/os-release && echo "${ID:-}")"
VERSION_ID="$(. /etc/os-release && echo "${VERSION_ID:-}")"
if [ "$OS_ID" != "ubuntu" ]; then
   echo "This script supports Ubuntu only (found: ${OS_ID:-unknown})."
   echo "See https://www.klayout.de/build.html for other systems."
   exit 1
fi

# Packages are in folders named after the major version (Ubuntu-22, Ubuntu-24)
FILE="klayout_${VERSION}-1_amd64.deb"
DEB_URL="${URL}/Ubuntu-${VERSION_ID%%.*}/${FILE}"
MD5=""
if [ "$VERSION" = "$PINNED_VERSION" ]; then
   MD5="${PINNED_MD5[$VERSION_ID]:-}"
   if [ -z "$MD5" ]; then
      echo "No pinned package for Ubuntu ${VERSION_ID} (available: ${!PINNED_MD5[*]})."
      exit 1
   fi
fi

VENV="${PREFIX}/klayout-venv-${VERSION}"
LINK="${PREFIX}/klayout-venv"

echo "========================================================"
echo " Installing KLayout"
echo "   Version:  ${VERSION}"
echo "   Ubuntu:   ${VERSION_ID}"
echo "   Package:  ${DEB_URL}"
echo "   Python:   ${VENV}"
echo "   Link:     ${LINK}"
echo "========================================================"

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

# -----------------------------------------------------------------------------
# 1. KLayout program
# -----------------------------------------------------------------------------

if command -v klayout >/dev/null && [ "$(klayout -b -v 2>/dev/null)" = "KLayout ${VERSION}" ]; then
   echo "KLayout ${VERSION} already installed: $(command -v klayout)"
else
   TMP="$(mktemp -d)"
   trap 'rm -rf "$TMP"' EXIT

   curl -fL --progress-bar -o "${TMP}/${FILE}" "$DEB_URL" || {
      echo "Download failed: ${DEB_URL}"; exit 1; }

   # Check the download against the expected checksum
   if [ -n "$MD5" ]; then
      GOT="$(md5sum "${TMP}/${FILE}" | cut -d' ' -f1)"
      if [ "$GOT" != "$MD5" ]; then
         echo "Checksum mismatch (expected ${MD5}, got ${GOT})"; exit 1
      fi
      echo "Checksum: OK"
   else
      echo "Checksum: not checked (no checksum known for this version)"
   fi

   # apt reads the file as an unprivileged user: make it readable
   chmod 755 "$TMP"
   chmod 644 "${TMP}/${FILE}"

   # python3-venv: for the Python environment below
   # python3-psutil: used by the PDK PCell library inside KLayout (KLayout
   # runs its scripts with the system Python, not with the environment below)
   $SUDO apt-get update -q
   $SUDO apt-get install -y "${TMP}/${FILE}" python3-venv python3-psutil
   rm -rf "$TMP"
   trap - EXIT
fi

# -----------------------------------------------------------------------------
# 2. Python environment for the PDK DRC / LVS scripts
#   A separate environment (venv) instead of the system Python: newer Ubuntu
#   versions do not allow pip installs into the system Python, and the
#   klayout package must have exactly the version of the program.
# -----------------------------------------------------------------------------

PY_SUDO=""
if [ ! -d "$PREFIX" ]; then
   mkdir -p "$PREFIX" 2>/dev/null || { sudo mkdir -p "$PREFIX"; }
fi
[ -w "$PREFIX" ] || PY_SUDO="sudo"

if [ -x "${VENV}/bin/python" ] && \
   [ "$("${VENV}/bin/python" -c 'import klayout; print(klayout.__version__)' 2>/dev/null)" = "$VERSION" ]; then
   echo "Python environment already installed: ${VENV}"
else
   $PY_SUDO rm -rf "$VENV"
   $PY_SUDO python3 -m venv "$VENV"
   $PY_SUDO "${VENV}/bin/pip" install -q --upgrade pip
   $PY_SUDO "${VENV}/bin/pip" install -q "klayout==${VERSION}" "${PY_PACKAGES[@]}"
fi
$PY_SUDO ln -sfn "$VENV" "$LINK"

# -----------------------------------------------------------------------------
# Check
# -----------------------------------------------------------------------------

echo
echo "klayout:        $(klayout -b -v 2>/dev/null || echo 'NOT FOUND')"
echo "Python package: $("${LINK}/bin/python" -c 'import klayout; print("klayout", klayout.__version__)' 2>/dev/null || echo 'NOT FOUND')"
echo
echo "Done. The flow finds the Python environment in ${LINK}"
echo "(or set KLAYOUT_PYTHON=<path to its python>)."
