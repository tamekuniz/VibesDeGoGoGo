#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
passed=0
failed=0

for t in "$ROOT"/tests/test-*.sh; do
    name=$(basename "$t")
    printf '=== RUN  %s ===\n' "$name"
    if bash "$t"; then
        printf -- '--- PASS %s ---\n' "$name"
        passed=$((passed + 1))
    else
        printf -- '--- FAIL %s ---\n' "$name"
        failed=$((failed + 1))
    fi
done

printf '\nSummary: %d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
