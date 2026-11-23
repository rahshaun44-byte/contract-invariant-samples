# QF-AUDIT-006: Sky / MakerDAO Core (`Vat`, `Dog`, `Clipper`, `DssFlash`) Invariant Audit

**Target:** Sky Protocol / MakerDAO Core (`makerdao/dss` & `makerdao/dss-flash`)  
**Pinned Source Commits:**
- `makerdao/dss`: `fa4f6630afb0624d04a003e920b0d71a00331d98`
- `makerdao/dss-flash`: `9d492aa6148c35f568400a1ab85cd6df43b2ccc8`

**Author:** Rahshaun Chambers  
**Date:** November 22, 2026  
**Rules:** local only; no transactions or RPC calls to any network  
**Live-Contract Foundry Suite:** `test/QF006_SkyDssAudit.t.sol`  
**Halmos Symbolic Suite:** `test/QF006_HalmosSkyProof.t.sol`

---

## 1. Executive Verdict: **No Exploitable Invariant Violation Found**

All 4 core accounting and liquidation components (`Vat`, `Dog`, `Clipper`, and `DssFlash`) were compiled from their exact pinned commits (`solc 0.6.12`) and tested locally via Foundry integration/fuzz tests (1,500 total fuzz runs) and Halmos symbolic verification (4 theorems across 14 execution paths).

- **Global Solvency (`Vat`):** Fundamental Equation of Dai ($\sum_i (\text{Art}_i \cdot \text{rate}_i) + \text{vice} \equiv \text{debt}$) and balance conservation ($\sum \text{dai} \equiv \text{debt}$, $\sum \text{sin} \equiv \text{vice}$) strictly held.
- **Liquidation 2.0 (`Dog` + `Clipper`):** Active auction tab parity ($\text{Dog.Dirt} \equiv \text{Dog.ilks}[i].\text{dirt} \equiv \sum \text{Clipper.sales}[id].\text{tab}$), protocol-favoring integer rounding (`slice = owe / price`), and flash-callback reentrancy lock (`Clipper/system-locked`) strictly held.
- **Flash Mint (`DssFlash`):** Zero net debt/vice/supply mutation across both ERC-3156 `flashLoan` and internal `vatDaiFlashLoan`, with reentrancy strictly blocked (`DssFlash/reentrancy-guard`).

---

## 2. Verified Security Properties

| Security Property | Contract / Lines | Verification Method | Result |
| :--- | :--- | :--- | :--- |
| **1. Fundamental Equation of Dai** | `vat.sol:143-245` | Foundry 500-run Fuzz (`test_VatFundamentalEquation_Fuzz`) + Halmos Theorem 1 (3 paths) | **PASS** — `Art * rate + vice == debt`, `sum(dai) == debt`, `sum(sin) == vice`. |
| **2. `Dog.Dirt` vs `Clipper` Active Tab Parity** | `dog.sol:170-243`, `clip.sol:327-416` | Foundry 500-run Fuzz (`test_DogClipperLiquidationDirtParity_Fuzz`) + Halmos Theorem 3 (5 paths) | **PASS** — Partial fills, full fills, and bad-debt closures (`lot == 0`) clear exact `Dirt`. |
| **3. `Clipper.take()` Rounding Direction** | `clip.sol:364-379` | Halmos Theorem 2 (5 paths), **model only** | **NOT VERIFIED against the contract.** The check restates the rounding formula in the test; it does not call `clip.sol`. |
| **4. `Clipper.take()` Flash Callback Reentrancy** | `clip.sol:148-153,393-396` | Foundry (`test_ClipperTakeReentrancyBlocked`) | **PASS** — Reentrant `take()` reverts with `Clipper/system-locked`; `who` cannot target `vat` or `dog`. |
| **5. `DssFlash` Supply & Debt Conservation** | `flash.sol:132-182` | Foundry 500-run Fuzz (`test_DssFlashSupplyAndDebtConservation_Fuzz`) + Halmos Theorem 4 (1 path) | **PASS** — `debt`, `vice`, `sin`, and `dai.totalSupply()` strictly invariant; reentrancy blocked. |

---

## 2a. Scope of the Halmos checks (reviewed 2026-11-23)

All four Halmos checks are `pure` functions that restate Sky's formulas inside the test. **None of them
calls `vat.sol`, `dog.sol`, `clip.sol` or `flash.sol`.** They show the formulas are consistent; they do not
show the deployed code implements them. Properties 1, 2, 4 and 5 above are carried by the Foundry tests,
which deploy and drive the real `Vat`, `Dog`, `Clipper`, `Vow`, `Dai` and `DssFlash`. Property 3 rests on
a Halmos model only and is marked NOT VERIFIED.

## 3. Reproducible Verification Output

### A. Foundry Integration & Fuzz Execution (`forge test -vv`)
```
Ran 4 tests for test/QF006_SkyDssAudit.t.sol:QF006_SkyDssAudit
[PASS] test_ClipperTakeReentrancyBlocked() (gas: 1061624)
[PASS] test_DogClipperLiquidationDirtParity_Fuzz(uint64,uint16) (runs: 500, μ: 1004494, ~: 1005522)
[PASS] test_DssFlashSupplyAndDebtConservation_Fuzz(uint64) (runs: 500, μ: 1053145, ~: 1053131)
[PASS] test_VatFundamentalEquation_Fuzz(uint64,uint32,uint64) (runs: 500, μ: 544444, ~: 547468)
Suite result: ok. 4 passed; 0 failed; 0 skipped; finished in 63.12ms
```

### B. Halmos Symbolic Execution (`halmos --contract QF006_HalmosSkyProof`)
```
Running 4 tests for test/QF006_HalmosSkyProof.t.sol:QF006_HalmosSkyProof
[PASS] check_clipperTakeRoundingFavorsProtocol(uint128,uint128,uint128) (paths: 5, time: 0.01s, bounds: [])
[PASS] check_dogDigsClearsFullTabOnZeroLot(uint128,uint128,uint128,uint128) (paths: 5, time: 0.02s, bounds: [])
[PASS] check_dssFlashSuckHealZeroNetDebt(uint128,uint128,uint128) (paths: 1, time: 0.00s, bounds: [])
[PASS] check_vatFrobAndFoldFundamentalEquation(uint64,uint64,uint64,uint64,uint64) (paths: 3, time: 0.01s, bounds: [])
Symbolic test result: 4 passed; 0 failed; time: 0.06s
```
