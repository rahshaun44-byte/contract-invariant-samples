# Uniswap v4 core

| | |
|---|---|
| Upstream | `uniswap/v4-core` |
| Commit tested | `e50237c43811bd9b526eff40f26772152a42daba` |
| Compiler | solc 0.8.26 (set by the upstream `foundry.toml`; Foundry downloads it) |
| Dependencies | Git submodules at the pinned commit (forge-std, OpenZeppelin, solmate) |
| Tools used | forge 1.8.5, halmos 0.3.3 |
| Last reproduced | 2026-11-23, from a clean clone |
| Status | No violation found; nothing to fix |

**Rerun:** `./run.sh` clones the pinned commit into a temporary folder, adds these tests and runs them.

**Expected output:** Foundry: `7 passed; 0 failed`  ·  Halmos: `5 passed; 0 failed`

## What was run
- **Foundry:** 7 tests including a 1,000-run fuzz, on the real `PoolManager` with test hooks
- **Halmos:** 5 checks; 2 call Uniswap code, 3 restate rules in the test (report §2a)

## What it shows
Hook deltas net to zero in the tested swaps; unsettled deltas make `unlock` revert; reentrant hooks and native-ETH take/settle stay solvent; `clear()` can't forgive debt; ERC-6909 ids are canonical.

## What it doesn't show
The exact-in/exact-out sign rule and the `NonzeroDeltaCount` bijection are marked NOT VERIFIED (model-only checks). No periphery, routers or real-world hooks. Fuzzing finds counterexamples but can't prove there are none.

Full write-up: [REPORT.md](REPORT.md) · Tests: [test/](test/)
