# Engagement scope and authorization (template)

> This is a starting template, not legal advice. Have a qualified attorney review it before using it
> for paid work.

Signed by both parties before any work begins.

**Client:** ____________________   **Contact:** ____________________   **Date:** __________

## 1. What is in scope
- Repository and commit: ____________________
- Contracts / files: ____________________ (about ____ lines of Solidity)
- Agreed invariants: attached list, approved by the client

## 2. How testing is done
- [ ] Source code only, on local test chains (default)
- [ ] Local forks of a live network, read-only (no transactions sent)
- [ ] Transactions on a named test network: ____________ (only if ticked, and only to contracts listed above)
- Never included: transactions on mainnet, or any action involving funds the client does not control

## 3. What the client receives
- Foundry test suite run against the real contracts at the pinned commit
- Halmos checks where suitable, with their bounds stated
- A written report: each invariant marked held, broken or not reached, plus a reproducing test for any finding
- Turnaround: ____ days from approval of the invariant list

## 4. What this is not
An invariant check is not a full security audit. A clean result means the listed invariants held under the
listed checks. It does not mean the code is free of vulnerabilities.

## 5. Confidentiality and publication
Findings stay confidential to the client. Nothing about this engagement is published without the client's
written consent.

## 6. Fee
$________, payable ____________ (e.g. on delivery).

Client signature: ____________________     Researcher signature: ____________________
