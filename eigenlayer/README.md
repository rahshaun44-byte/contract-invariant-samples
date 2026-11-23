# EigenLayer core

| | |
|---|---|
| Upstream | `Layr-Labs/eigenlayer-contracts` |
| Commit tested | `29b57bf1010366d840b55213634efe72f66b6358` |
| Compiler | solc 0.8.30 (set by the upstream `foundry.toml`; Foundry downloads it) |
| Dependencies | Git submodules at the pinned commit (forge-std, OpenZeppelin 4.9.0) |
| Tools used | forge 1.8.5, halmos 0.3.3 |
| Last reproduced | 2026-11-23, from a clean clone |
| Status | No violation found; nothing to fix |

**Rerun:** `./run.sh` clones the pinned commit into a temporary folder, adds these tests and runs them.

**Expected output:** Foundry: `4 passed; 0 failed`  ·  Halmos: `4 passed; 0 failed`

## What was run
- **Foundry:** 4 fuzz tests, 256 runs each, on real `StrategyManager`, `DelegationManager`, `AllocationManager`, `StrategyBase` behind proxies
- **Halmos:** 4 checks on the real `Snapshots` and `Pausable` code

## What it shows
Within the fuzzed ranges: deposits and withdrawals can't create value; slashing never pays out more than was deposited; new depositors after a slash get no inflated shares; operator magnitudes stay conserved.

## What it doesn't show
Halmos could not handle `SlashingLib`'s `mulDiv`, so that arithmetic is covered by fuzzing only. Says nothing about EigenPods, rewards, or off-chain components. Fuzzing finds counterexamples but can't prove there are none.

Full write-up: [REPORT.md](REPORT.md) · Tests: [test/](test/)
