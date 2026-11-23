#!/usr/bin/env bash
# Reproduce the Uniswap v4-core sample from a clean clone. Local only.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
git clone --quiet https://github.com/uniswap/v4-core "$WORK/v4-core"
cd "$WORK/v4-core"
git checkout --quiet e50237c43811bd9b526eff40f26772152a42daba
git submodule update --init --recursive --quiet
mkdir -p test/audit && cp "$HERE"/test/audit/QF005_*.t.sol test/audit/
forge test --match-path 'test/audit/*' -vv
if command -v halmos >/dev/null; then halmos --contract QF005_HalmosFlashAccountingProof; else echo "halmos not installed; skipping symbolic checks"; fi
