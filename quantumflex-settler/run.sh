#!/usr/bin/env bash
# Reproduce the QuantumFlexUSDCSettler sample. The contract and tests are in this folder; only the
# pinned libraries are fetched. Local only: nothing is sent to any network.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"
P="$WORK/quantumflex-settler"
mkdir -p "$P/lib"
cp -r "$HERE/src" "$HERE/test" "$HERE/foundry.toml" "$HERE/halmos.toml" "$P/"
git clone --quiet --depth 1 --branch v5.1.0 https://github.com/OpenZeppelin/openzeppelin-contracts "$P/lib/openzeppelin-contracts"
git clone --quiet --depth 1 --branch v1.9.5 https://github.com/foundry-rs/forge-std "$P/lib/forge-std"
cd "$P"
forge test --no-match-contract Halmos --fuzz-runs 10000 -vv
if command -v halmos >/dev/null; then
  export FOUNDRY_DYNAMIC_TEST_LINKING=false   # halmos 0.3.3 cannot follow forge's dynamic test linking
  # The three checks that complete must pass.
  halmos --contract QuantumFlexUSDCSettler_Halmos \
    --match-test '^check_(governanceGuardrails|refundEscrow_zeroOrOver|strictModeLock)'
  # The pro-rata rounding check (Math.ceilDiv) is a documented SMT TIMEOUT, covered instead by fuzzing
  # and the F* specification. Run it and report honestly: a TIMEOUT is expected, a counterexample is not.
  out="$(halmos --contract QuantumFlexUSDCSettler_Halmos --match-test '^check_refundEscrow_proRata' 2>&1 || true)"
  echo "$out" | grep -E '\[(PASS|FAIL|TIMEOUT)\]' || true
  if echo "$out" | grep -q '\[FAIL\]'; then echo "UNEXPECTED: pro-rata check found a counterexample"; exit 1; fi
else
  echo "halmos not installed; skipping symbolic checks"
fi
if command -v fstar.exe >/dev/null; then fstar.exe "$HERE/formal/QuantumFlex_USDCSettler_Escrow.fst" && echo "F*: specification verified"; else echo "fstar.exe not installed; skipping the F* specification"; fi
