# Sky / MakerDAO dss + dss-flash

| | |
|---|---|
| Upstream | `makerdao/dss + makerdao/dss-flash` |
| Commit tested | `fa4f6630afb0624d04a003e920b0d71a00331d98 / 9d492aa6148c35f568400a1ab85cd6df43b2ccc8` |
| Compiler | solc 0.6.12 (set by the upstream `foundry.toml`; Foundry downloads it) |
| Dependencies | Both repos cloned at the pinned commits; the tests need no other libraries |
| Tools used | forge 1.8.5, halmos 0.3.3 |
| Last reproduced | 2026-11-23, from a clean clone |
| Status | No violation found; nothing to fix |

**Rerun:** `./run.sh` clones the pinned commit into a temporary folder, adds these tests and runs them.

**Expected output:** Foundry: `4 passed; 0 failed`  ·  Halmos: `4 passed; 0 failed`

## What was run
- **Foundry:** 4 tests, 500 runs each, on real `Vat`, `Dog`, `Clipper`, `Vow`, `Dai`, `DssFlash`
- **Halmos:** 4 model checks; none call Sky code (report §2a)

## What it shows
Within the fuzzed ranges: the Fundamental Equation of Dai holds; `Dog.Dirt` matches live auction tabs through partial, full and bad-debt liquidations; flash loans leave debt and supply unchanged; `Clipper.take` blocks reentrancy.

## What it doesn't show
Clipper rounding direction is marked NOT VERIFIED (model only). No oracles, governance, or the newer Sky contracts. Fuzzing finds counterexamples but can't prove there are none.

Full write-up: [REPORT.md](REPORT.md) · Tests: [test/](test/)
