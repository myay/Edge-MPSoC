#!/usr/bin/env bash
# =============================================================================
# Install OpenROAD (includes OpenSTA) on Ubuntu from the prebuilt packages
#
# Usage: ./install_openroad.sh [version]
#   no argument  -> the pinned version below (reproducible results)
#   latest       -> newest release
#   <version>    -> a specific release, e.g. 26Q2-1164-g08f67ee5ec
#                   (no checksum check: the API only lists the latest release)
#
# Prebuilt .deb packages are provided by Precision Innovations via
# OpenROAD VaultLink (https://vaultlink.precisioninno.com), one per Ubuntu
# version. The package installs
#   /usr/bin/openroad   floorplan, placement, CTS, routing (+ built-in OpenSTA)
#   /usr/bin/sta        OpenSTA standalone (static timing analysis)
# apt installs the required system libraries (Qt, Tcl, ...). Needs sudo.
# =============================================================================

set -euo pipefail

API="https://vaultlink.precisioninno.com/api"
PINNED_VERSION="26Q2-1164-g08f67ee5ec"   # released 2026-05-14
# Checksums (base64-encoded MD5) of the pinned packages, from the release information
declare -A PINNED_MD5=(
   [22.04]="LcpJMXdUg+sN6NvP0vu82A=="
   [24.04]="+1hKUJeH+uFmJ24UjnUk3g=="
)

VERSION="${1:-$PINNED_VERSION}"

for tool in curl python3; do
   command -v "$tool" >/dev/null || { echo "Missing tool: $tool (sudo apt install $tool)"; exit 1; }
done

# Ubuntu version decides which package to take.
# Read in a subshell: /etc/os-release defines its own VERSION variable,
# which would overwrite ours.
OS_ID="$(. /etc/os-release && echo "${ID:-}")"
VERSION_ID="$(. /etc/os-release && echo "${VERSION_ID:-}")"
if [ "$OS_ID" != "ubuntu" ]; then
   echo "This script supports Ubuntu only (found: ${OS_ID:-unknown})."
   echo "See https://openroad.readthedocs.io (Docker or building from source)."
   exit 1
fi

# Expected checksum (base64-encoded MD5); empty means: no check
if [ "$VERSION" = "latest" ]; then
   # Release information (version and file list as JSON)
   INFO="$(curl -fsSL "${API}/releases/latest")"
   VERSION="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])' <<< "$INFO")"
   FILE="openroad_${VERSION}_amd64-ubuntu-${VERSION_ID}.deb"
   MD5="$(python3 -c '
import json, sys
files = json.load(sys.stdin)["files"]
print(next((f["mD5"] for f in files if f["name"] == sys.argv[1]), ""))' "$FILE" <<< "$INFO")"
   if [ -z "$MD5" ]; then
      echo "No package for Ubuntu ${VERSION_ID} in release ${VERSION}. Available:"
      python3 -c 'import json,sys; [print("   " + f["name"]) for f in json.load(sys.stdin)["files"]]' <<< "$INFO"
      exit 1
   fi
elif [ "$VERSION" = "$PINNED_VERSION" ]; then
   FILE="openroad_${VERSION}_amd64-ubuntu-${VERSION_ID}.deb"
   MD5="${PINNED_MD5[$VERSION_ID]:-}"
   if [ -z "$MD5" ]; then
      echo "No pinned package for Ubuntu ${VERSION_ID} (available: ${!PINNED_MD5[*]})."
      echo "Try: $0 latest"
      exit 1
   fi
else
   FILE="openroad_${VERSION}_amd64-ubuntu-${VERSION_ID}.deb"
   MD5=""
fi

echo "========================================================"
echo " Installing OpenROAD"
echo "   Version:  ${VERSION}"
echo "   Ubuntu:   ${VERSION_ID}"
echo "   Package:  ${FILE}"
echo "========================================================"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

curl -fL --progress-bar -o "${TMP}/${FILE}" "${API}/releases/${VERSION}/${FILE}/download" || {
   echo "Download failed: ${FILE}"; exit 1; }

# Check the download against the expected checksum
if [ -n "$MD5" ]; then
   GOT="$(python3 -c '
import base64, hashlib, sys
print(base64.b64encode(hashlib.md5(open(sys.argv[1], "rb").read()).digest()).decode())' "${TMP}/${FILE}")"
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

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"
$SUDO apt-get update -q
$SUDO apt-get install -y "${TMP}/${FILE}"

# -----------------------------------------------------------------------------
# Check
# -----------------------------------------------------------------------------

echo
echo "openroad: $(openroad -version 2>/dev/null || echo 'NOT FOUND')"
command -v sta >/dev/null && echo "sta:      $(command -v sta)" || echo "sta:      NOT FOUND"
