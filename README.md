# Contract invariant samples

Solidity invariant checks I ran on five public, heavily audited protocols, plus one on a contract of my
own. Each one reruns from a clean clone with a single command, so you can check my work instead of
taking my word for it.

| Sample | Target (pinned) | Foundry (real contracts, nothing mocked) | Halmos (bounded symbolic) | Result |
|---|---|---|---|---|
| [EigenLayer](eigenlayer/) | `Layr-Labs/eigenlayer-contracts` @ `29b57bf` | 4 tests, 256 runs each | 4 checks, real `Snapshots` + `Pausable` | No violation found |
| [Uniswap v4](uniswap-v4/) | `uniswap/v4-core` @ `e50237c` | 7 tests incl. 1,000-run fuzz, real `PoolManager` | 5 checks; 3 don't reach Uniswap code (report §2a) | No violation found; 2 properties marked **not verified** |
| [Sky / MakerDAO](sky-dss/) | `makerdao/dss` @ `fa4f663` + `dss-flash` @ `9d492aa` | 4 tests, 500 runs each, real `Vat`/`Dog`/`Clipper`/`DssFlash` | 4 model checks; none reach Sky code (report §2a) | No violation found; 1 property marked **not verified** |
| [Morpho Blue](morpho-blue/) | `morpho-org/morpho-blue` @ `339a885` | 4 tests, 500 runs each | 4 checks; 2 don't reach `Morpho.sol` (report §2a) | No violation found; 1 property marked **not verified** |
| [Base Nitro validator](base-nitro-validator/) | `base/nitro-validator` @ `0ea0d12` | 8 unit tests on certificate parsing | none | No violation found |
| [QuantumFlexUSDCSettler](quantumflex-settler/) (**my own contract**, not independent) | source included | 104 tests incl. invariant suite, 10,000 fuzz runs | 3 PASS (54 paths) + 1 documented TIMEOUT; plus an F* proof of the refund rounding rule | No violation found |

Three reports carry their own corrections. A review found that some Halmos checks restated a formula
inside the test instead of calling the contract, so the properties that rested only on those checks are
marked "not verified". I'd rather show you that than a table that overstates what was checked.

## Rerun it yourself

Needs [Foundry](https://getfoundry.sh); [Halmos](https://github.com/a16z/halmos) is optional.

```bash
./eigenlayer/run.sh     # each script clones the pinned commit into a temp dir, adds the tests, runs them
./uniswap-v4/run.sh
./sky-dss/run.sh
./morpho-blue/run.sh
./base-nitro-validator/run.sh
./quantumflex-settler/run.sh
```

All six were last reproduced from clean clones on 2026-11-23 with forge 1.8.5, halmos 0.3.3 and F* 2026.09.27.

## What these are and aren't

- They check specific invariants, listed in each report. They are not full audits.
- Fuzzing finds counterexamples; it doesn't prove there are none. Halmos checks are bounded, and each
  report states what they cover.
- Everything ran locally. No transactions were sent to any network.

## How I work

[Security policy](SECURITY_POLICY.md) · [Responsible disclosure](RESPONSIBLE_DISCLOSURE.md) · [Engagement template](CLIENT_AUTHORIZATION.md)

## Work with me

**Don't take my word for it. Clone this repository, run the tests, and check the results yourself.**

I do fixed-scope invariant verification: **Starter $250** for one small contract or hook,
**Professional $750** for 1–3 contracts or one upgrade diff, and **Advanced $1,500** for larger systems. Each includes an agreed invariant
list, Foundry tests against your real contracts, Halmos where it fits, a report with remediation advice,
one retest, and the tests to keep in CI. Full details, and what these methods can and can't establish:
[OFFER.md](OFFER.md).

Contact: quantumhat232@gmail.com

My main project is [Deadstop](https://github.com/rahshaun44-byte/deadstop): it blocks AI agent tool calls
your policy doesn't allow, before they run, and journals allowed calls first.

## License

The test files and scripts here are MIT. The protocols they test keep their own licenses and are
fetched from their upstream repos, not copied here.
