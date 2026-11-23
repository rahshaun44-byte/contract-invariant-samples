# Security research policy

How I test. This applies to everything in this repository and to all client work.

1. **Source first.** I work from public source code, or from source a client gives me.
2. **Local only.** I compile and run everything on my own machine, against local test chains or local
   forks. I send no transactions to any live network, mainnet or testnet, unless a client has authorized
   it in writing (see [CLIENT_AUTHORIZATION.md](CLIENT_AUTHORIZATION.md)).
3. **No access to anyone else's funds or systems.** I don't attempt to move, freeze or touch other
   people's assets, and I don't probe production infrastructure.
4. **Evidence before claims.** I call something a vulnerability only when a runnable test reproduces it.
   Anything weaker is labelled an observation or a design note.
5. **Disclosure before publication.** Findings go privately to the affected team first (see
   [RESPONSIBLE_DISCLOSURE.md](RESPONSIBLE_DISCLOSURE.md)). I never ask for payment as a condition of
   telling someone about a problem in their code.
6. **Licenses respected.** This repository holds only my own tests, scripts and reports. Upstream code is
   fetched from its own repository at a pinned commit and keeps its own license.
