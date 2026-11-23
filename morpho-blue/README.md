# Morpho Blue

| | |
|---|---|
| Upstream | `morpho-org/morpho-blue` |
| Commit tested | `339a8858` |
| Compiler | solc 0.8.19 (set by the upstream `foundry.toml`; Foundry downloads it) |
| Dependencies | Git submodules at the pinned commit (forge-std, solmate) |
| Tools used | forge 1.8.5, halmos 0.3.3 |
| Last reproduced | 2026-11-23, from a clean clone |
| Status | No violation found; nothing to fix |

**Rerun:** `./run.sh` clones the pinned commit into a temporary folder, adds these tests and runs them.

**Expected output:** Foundry: `4 passed; 0 failed`  ·  Halmos: `4 passed; 0 failed`

## What was run
- **Foundry:** 4 tests, 500 runs each, on the real `Morpho.sol`
- **Halmos:** 4 checks; 2 don't reach `Morpho.sol` (report §2a)

## What it shows
Within the fuzzed ranges: supply/borrow/repay/withdraw stay solvent; share-math round trips don't profit; bad-debt socialisation conserves cash; flash-loan and callback paths stay solvent.

## What it doesn't show
Interest-accrual conservation is marked NOT VERIFIED; Morpho's own Certora specs cover it. No IRMs, oracles or periphery. Fuzzing finds counterexamples but can't prove there are none.

Full write-up: [REPORT.md](REPORT.md) · Tests: [test/](test/)
