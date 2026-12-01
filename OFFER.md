# Independent smart contract invariant verification

**QuantumFlex (Rahshaun Chambers): fixed-scope, reproducible verification.**

Find out whether your contracts keep their critical properties (balances that always add up, funds that
can always leave, roles that can't be bypassed) under adversarial and unexpected inputs. You don't have to
take my word for the result: you get the tests, and you can rerun them yourself.

## Packages

| Package | Scope | Price |
|---|---|---|
| Starter | One small contract or hook (up to ~200 lines), up to 3 invariants, 3–5 days | $250 |
| Professional | 1–3 contracts (up to ~800 lines) or one upgrade diff, up to 8 invariants, plus a CycloneDX 1.6 CBOM of the in-scope code, 5–7 days | $750 |
| Advanced | Multi-contract system (up to ~2,000 lines), up to 15 invariants, CBOM, one bounded fix patch with a regression test, two retests, 7–10 days | $1,500 |

Larger systems are quoted separately.

## Every engagement includes

1. Agreeing the scope and the critical invariants with you before any testing starts.
2. Foundry tests written against your actual contracts, nothing mocked out.
3. 10,000 fuzz runs per applicable invariant test.
4. Halmos symbolic checks where they fit, with their bounds and limits written down.
5. A technical report with reproducible evidence for every result.
6. Remediation advice for anything that breaks.
7. One retest of the fixes we agree on.
8. The test suite, yours to keep running in CI.

## Delivery

- Turnaround: per package above, counted from the agreed invariant list.
- Everything runs in isolated local environments: no transactions on any live network, and no access to
  production funds or private infrastructure.
- Every finding states its assumptions and limits.
- Scope and authorization are agreed in writing first ([template](CLIENT_AUTHORIZATION.md)).

## What these methods can and can't establish

| Method | What a pass means | What it doesn't mean |
|---|---|---|
| Foundry fuzzing | No counterexample was found across the inputs and call sequences tried. | It isn't exhaustive. Bugs outside the explored inputs can remain. |
| Halmos | The property holds on every symbolic path within the stated bounds (loop depth, array sizes). | Nothing beyond those bounds. Some arithmetic (e.g. 512-bit `mulDiv`) can time out and is then fuzzed instead. |
| F* / Z3 | A mathematical specification is consistent and has the proved property. | It doesn't prove the deployed Solidity implements that specification. |

A clean result means the agreed invariants held under these checks. It is not a guarantee that the code is
free of vulnerabilities, and this is not a full security audit.

## Why this way

I don't ask you to trust a security claim. You get the tests, the results and the commands, and you can
check every result yourself. See the [samples](README.md): five public protocols, rerunnable with one
command.

**Contact:** quantumhat232@gmail.com
