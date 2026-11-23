#!/usr/bin/env bash
# Reproduce the Sky (MakerDAO) dss + dss-flash sample. Builds a small Foundry project around the
# pinned upstream sources. Local only.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
P="$WORK/sky-dss-check"
mkdir -p "$P/lib" "$P/test" "$P/src"
git clone --quiet https://github.com/makerdao/dss "$P/lib/dss"
git -C "$P/lib/dss" checkout --quiet fa4f6630afb0624d04a003e920b0d71a00331d98
git clone --quiet https://github.com/makerdao/dss-flash "$P/lib/dss-flash"
git -C "$P/lib/dss-flash" checkout --quiet 9d492aa6148c35f568400a1ab85cd6df43b2ccc8
cp "$HERE"/foundry.toml "$P/"
cp "$HERE"/test/QF006_*.t.sol "$P/test/"
cd "$P"
forge test -vv
if command -v halmos >/dev/null; then halmos --contract QF006_HalmosSkyProof; else echo "halmos not installed; skipping symbolic checks"; fi
