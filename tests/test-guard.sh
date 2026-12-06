#!/usr/bin/env bash
# Test physical guards (block push to main/master & force push) and time-budget circuit breaker.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$ROOT/lib/config.sh"
# shellcheck source=/dev/null
. "$ROOT/lib/worktree.sh"
# shellcheck source=/dev/null
. "$ROOT/lib/guard.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-guard.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# 1. Branch name guard
if vdggg_guard_check_branch_safe "main" 2>/dev/null; then
    echo "FAIL: main should be blocked" >&2; exit 1
fi
if vdggg_guard_check_branch_safe "master" 2>/dev/null; then
    echo "FAIL: master should be blocked" >&2; exit 1
fi
vdggg_guard_check_branch_safe "vdggg/issue-1"

# 2. Physical pre-push hook inside isolated worktree
bare="$tmp/origin.git"
repo="$tmp/repo"
wt="$tmp/wt"
git init --bare -b main "$bare" >/dev/null
git init -b main "$repo" >/dev/null
git -C "$repo" config user.email "test@example.com"
git -C "$repo" config user.name "Test"
git -C "$repo" remote add origin "$bare"
echo "hello" > "$repo/file.txt"
git -C "$repo" add file.txt
git -C "$repo" commit -m "init" >/dev/null
git -C "$repo" push -u origin main >/dev/null 2>&1

vdggg_worktree_create "$repo" "vdggg/test-branch" "$wt" >/dev/null
vdggg_guard_install_hooks "$repo" "$wt"

# Pushing to feature branch should succeed
echo "v2" > "$wt/file.txt"
git -C "$wt" add file.txt
git -C "$wt" commit -m "feat change" >/dev/null
git -C "$wt" push -u origin vdggg/test-branch >/dev/null 2>&1

# Pushing to main from worktree MUST be blocked by pre-push hook
if git -C "$wt" push origin HEAD:main >/dev/null 2>&1; then
    echo "FAIL: push to main was NOT blocked by pre-push hook" >&2; exit 1
fi

# Force push (rewritten history) to feature branch MUST be blocked by pre-push hook
git -C "$wt" commit --amend -m "rewritten" >/dev/null
if git -C "$wt" push --force origin vdggg/test-branch >/dev/null 2>&1; then
    echo "FAIL: force push was NOT blocked by pre-push hook" >&2; exit 1
fi

# 3. Time-budget circuit breaker
now=$(date -u +"%s")
old=$((now - 180))
if vdggg_guard_check_time_budget "$old" 1 2>/dev/null; then
    echo "FAIL: expired time budget should fail" >&2; exit 1
fi
vdggg_guard_check_time_budget "$now" 5

echo "test-guard OK"
