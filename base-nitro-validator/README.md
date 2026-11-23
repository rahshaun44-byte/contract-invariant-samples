# Base Nitro validator

| | |
|---|---|
| Upstream | `base/nitro-validator` |
| Commit tested | `0ea0d12366b4fa44f9e07e4755f2ad36561cb674` |
| Compiler | solc 0.8.26 (set by the upstream `foundry.toml`; Foundry downloads it) |
| Dependencies | Git submodules at the pinned commit (forge-std v1.9.4) |
| Tools used | forge 1.8.5, halmos 0.3.3 |
| Last reproduced | 2026-11-23, from a clean clone |
| Status | No violation found; nothing to fix |

**Rerun:** `./run.sh` clones the pinned commit into a temporary folder, adds these tests and runs them.

**Expected output:** Foundry: `8 passed; 0 failed`

## What was run
- **Foundry:** 8 unit tests on the real `CertManager` basicConstraints and extension checks
- **Halmos:** none

## What it shows
CA and leaf certificates are accepted or rejected correctly for each `cA` / path-length encoding tested, including the layered check that rejects a path length on a leaf.

## What it doesn't show
Four encodings, not a DER fuzz campaign. No signature checks, chain building or P-384 verification. Fuzzing finds counterexamples but can't prove there are none.

Full write-up: [REPORT.md](REPORT.md) · Tests: [test/](test/)
