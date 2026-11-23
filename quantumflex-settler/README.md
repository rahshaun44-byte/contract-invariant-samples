# QuantumFlexUSDCSettler (my own contract)

**Unlike the other samples, this is a contract I wrote.** It's here to show the standard I hold my own
code to. Testing your own code is not independent review; judge it as a worked example of the method.

| | |
|---|---|
| What it is | A USDC bounty settler: payouts need EIP-712 settlements signed by an M-of-N quorum of registered P-256 (secp256r1) attester keys, gated on reported quantum-hardware correlation metrics, with replay protection and a payout cap. Funded from an escrow whose depositors keep pro-rata refund rights. Plus a strict-mode lock, pause and owner guardrails. |
| Source | [`src/QuantumFlexUSDCSettler.sol`](src/QuantumFlexUSDCSettler.sol), 763 lines, MIT |
| Compiler | solc 0.8.24 (`evm_version = paris`, optimizer 200) |
| Dependencies | OpenZeppelin Contracts v5.1.0 and forge-std v1.9.5, fetched at those tags by `run.sh` |
| Tools used | forge 1.8.5, halmos 0.3.3, F* 2026.09.27 |
| Deployment | Arc **testnet** only (`0x651D…d6ba`). Not on any mainnet; it has never held real funds. |
| Last reproduced | 2026-11-23, from a clean folder |

**Rerun:** `./run.sh` copies the contract and tests into a temporary folder, fetches the pinned libraries,
and runs Foundry, then Halmos and F* if they're installed.

**Expected output:**
- Foundry: `104 tests passed, 0 failed` (with `--fuzz-runs 10000`)
- Halmos: `3 passed; 0 failed`, then `[TIMEOUT] check_refundEscrow_proRataFairnessAndNoDilution`
- F*: `Verified module: QuantumFlex_USDCSettler_Escrow` / `All verification conditions discharged successfully`

## What was run

**Foundry: 104 tests in 7 suites, 10,000 fuzz runs per fuzz test.** Unit tests, a stateful invariant suite,
hardening regressions for earlier internal findings, a differential test of the recompute path, and tests
of the physical-control gates.

**Halmos: 4 bounded symbolic checks.**

| Check | Result | Paths |
|---|---|---|
| `check_governanceGuardrailsAndZeroShotFailClosed` | PASS | 48 |
| `check_refundEscrow_zeroOrOverDepositAlwaysReverts` | PASS | 3 |
| `check_strictModeLockAndNoUsdcEmergencyDrain` | PASS | 3 |
| `check_refundEscrow_proRataFairnessAndNoDilution` | **TIMEOUT** (~60 s) | 17 explored |

The timeout is the solver failing on the nonlinear `Math.ceilDiv` arithmetic in the pro-rata refund, not a
counterexample. `run.sh` treats a timeout there as expected and a counterexample as a failure.

**F*: the pro-rata refund specification** ([`formal/QuantumFlex_USDCSettler_Escrow.fst`](formal/QuantumFlex_USDCSettler_Escrow.fst)).
It proves, for the mathematical model of `refundEscrow`, that rounding the nominal deduction up with
`ceilDiv` never deducts more than the depositor's balance and never dilutes the remaining depositors
(A1·T0 ≥ A0·T1), and that rounding down instead would. Verifies in about 0.3 s, with no admitted lemmas.

## What it shows
- Within the fuzzed ranges, deposits, payouts and refunds conserve funds, and payouts need a valid
  attester quorum.
- The governance guardrails, the strict-mode lock and the zero/over-deposit refund reverts hold on every
  symbolic path within Halmos's bounds.
- The refund rounding rule is mathematically non-diluting.

## What it doesn't show
- The contract's own header calls it "production-grade". It has only ever been deployed to a testnet and
  has not been independently reviewed; read that header as a design goal.
- **The F* proof is about a model, not the bytecode.** It shows the rounding rule is correct; it doesn't
  prove the Solidity implements exactly that rule. That link rests on the Foundry tests and on reading the
  code.
- The rounding property has no symbolic coverage (Halmos timeout); fuzzing and the F* model carry it.
- No independent review. Every test here was written by the contract's author.
- Fuzzing finds counterexamples; it can't prove there are none.

Full write-up: [REPORT.md](REPORT.md)
