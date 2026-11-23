# QuantumFlexUSDCSettler: verification report

**Author:** Rahshaun Chambers (also the contract's author: this is not an independent review)
**Rules:** local only; no transactions or RPC calls to any network
**Reproduced:** 2026-11-23, clean folder, forge 1.8.5 · halmos 0.3.3 · F* 2026.09.27

## Results

| Method | Scope | Result |
|---|---|---|
| Foundry | 104 tests in 7 suites, `--fuzz-runs 10000` | 104 passed, 0 failed |
| Halmos | 4 bounded symbolic checks | 3 PASS (54 paths); 1 TIMEOUT (pro-rata `ceilDiv`) |
| F* + Z3 | Pro-rata refund rounding specification | Verified, ~0.3 s, no admitted lemmas |

## Notes on method
- **Halmos and forge's dynamic test linking.** With forge 1.8.5, Halmos 0.3.3 fails every check in
  `setUp()` ("Unsupported cheat code: deployCode") unless `FOUNDRY_DYNAMIC_TEST_LINKING=false` is set.
  `run.sh` sets it. Without it you get "0 passed; 4 failed" in 0.01 s, which is a tooling failure, not
  a property failure.
- **The timeout.** `check_refundEscrow_proRataFairnessAndNoDilution` explores 17 paths and then times
  out on nonlinear multiplication and division inside `Math.ceilDiv`. That property is carried by
  fuzzing (Foundry) and by the F* model.
- **Model vs implementation.** The F* file models `refundEscrow`'s rounding rule mathematically. It
  establishes the rule is non-diluting; it does not prove the compiled contract implements the rule.

## Not included here
Earlier internal notes cite a 247-test transport suite, 44 mutation-tested cases and a 12/12 recovery
drill. Those cover the off-chain payment transport, not this contract, and aren't reproduced in this
repository, so they're not claimed here. The 50,000-fuzz-run figure from those notes is replaced by the
10,000 runs `run.sh` actually uses.
