#!/usr/bin/env bash
# =============================================================================
# Board Build Runner
# Usage: ./run.sh [/path/to/pulp_axi]
# =============================================================================

set -euo pipefail

# Anchor directories to script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

echo "========================================================"
echo " Starting Vivado Flow for target: $(basename "${SCRIPT_DIR}")"
echo " Working Dir:   ${SCRIPT_DIR}"
echo "========================================================"

# Navigate to board directory and execute Vivado
cd "${SCRIPT_DIR}"
vivado -mode batch -source run_synth.tcl

