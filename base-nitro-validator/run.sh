#!/usr/bin/env bash
# Reproduce the Base Nitro validator sample from a clean clone. Local only.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
git clone --quiet https://github.com/base/nitro-validator "$WORK/nitro-validator"
cd "$WORK/nitro-validator"
git checkout --quiet 0ea0d12366b4fa44f9e07e4755f2ad36561cb674
git submodule update --init --recursive --quiet
cp "$HERE"/test/BasicConstraintsRegression.t.sol test/
forge test --match-path test/BasicConstraintsRegression.t.sol -vv
