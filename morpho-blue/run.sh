#!/usr/bin/env bash
# Reproduce the Morpho Blue sample from a clean clone. Local only.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
COMMIT=339a8858
git clone --quiet https://github.com/morpho-org/morpho-blue "$WORK/morpho-blue"
cd "$WORK/morpho-blue"
git checkout --quiet "$COMMIT"
git submodule update --init --recursive --quiet
mkdir -p test/audit && cp "$HERE"/test/audit/QF007_*.t.sol test/audit/
forge test --match-contract QF007_MorphoBlueAudit --fuzz-runs 500 -vv
if command -v halmos >/dev/null; then halmos --contract QF007_HalmosMorphoProof; else echo "halmos not installed; skipping symbolic checks"; fi
