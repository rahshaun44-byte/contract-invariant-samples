# Base Nitro validator: X.509 basicConstraints handling

- **Target:** `base/nitro-validator` @ `0ea0d12366b4fa44f9e07e4755f2ad36561cb674`
- **Code under test:** `CertManager._verifyBasicConstraintsExtension` and `CertManager._verifyExtensions`,
  called through a thin harness that only exposes them (`CertManagerHarnessLocal`). No logic is re-implemented.
- **Method:** 8 Foundry unit tests on hand-built DER inputs. No fuzzing, no Halmos.
- **Rules:** local only; no transactions or RPC calls to any network.
- **Result:** all 8 behave as the certificate rules require. No violation found.

## What is checked

| Input (`basicConstraints` value) | As a CA cert | As a leaf cert |
|---|---|---|
| `cA` omitted (`3000`) | rejected (`InvalidBasicConstraints`) | accepted, path length -1 |
| `cA = FALSE` (`3003010100`) | rejected | accepted, path length -1 |
| `cA = TRUE` (`30030101ff`) | accepted, path length -1 | rejected |
| path length without `cA` (`3003020100`) | rejected | accepted by the parser with path length 0, then rejected by `_verifyExtensions` (`InvalidExtension`) |

The last row is the interesting one. The basicConstraints parser on its own would accept a leaf that carries
a path length, and it is the outer extension check that refuses it. These tests pin that layering down, so a
future refactor that moves or drops the outer check fails loudly.

## Limits

These are regression tests on four encodings, not a fuzz campaign over DER. They don't cover
signature verification, chain building or the P-384 verifier.
