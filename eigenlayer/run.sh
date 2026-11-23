#!/usr/bin/env bash
# Reproduce the EigenLayer sample from a clean clone. Local only: sends nothing to any network
# beyond fetching the public source.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
COMMIT=29b57bf1010366d840b55213634efe72f66b6358
git clone --quiet https://github.com/Layr-Labs/eigenlayer-contracts "$WORK/eigenlayer-contracts"
cd "$WORK/eigenlayer-contracts"
git checkout --quiet "$COMMIT"
git submodule update --init --recursive --quiet
mkdir -p src/test/qf && cp "$HERE"/test/QF008_*.t.sol src/test/qf/
forge test --match-contract QF008_EigenLayerCoreAudit -vv
if command -v halmos >/dev/null; then halmos --contract QF008_HalmosEigenLayerProof; else echo "halmos not installed; skipping symbolic checks"; fi
