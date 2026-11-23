#!/usr/bin/env bash
# Rerun every sample from clean clones and print a summary. Local only.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
command -v forge >/dev/null || { echo "Foundry is required: https://getfoundry.sh"; exit 1; }
echo "forge: $(forge --version | head -1)"
command -v halmos >/dev/null && echo "halmos: $(halmos --version 2>&1 | head -1)" || echo "halmos: not installed (symbolic checks will be skipped)"
status=0
for s in eigenlayer uniswap-v4 sky-dss morpho-blue base-nitro-validator quantumflex-settler; do
  log="$WORK/$s.log"
  if "$HERE/$s/run.sh" "$WORK/$s" >"$log" 2>&1; then r=PASS; else r=FAIL; status=1; fi
  printf '%-22s %-5s %s\n' "$s" "$r" "$(grep -aE 'tests passed|Symbolic test result|\[TIMEOUT\]|F\*:' "$log" | sed -E 's/\x1b\[[0-9;]*m//g; s/^ *↪ *//; s/^Ran [0-9]+ test suites? in [^:]*: //; s/;? ?finished in.*//; s/time:.*//; s/ check_[A-Za-z_]+\(.*/ (pro-rata check, expected)/' | awk '!seen[$0]++' | tr '\n' ' ')"
done
echo "logs: $WORK"
exit $status
