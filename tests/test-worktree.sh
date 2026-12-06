#!/usr/bin/env bash
# Test git worktree creation and cleanup.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$ROOT/lib/worktree.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-wt.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

repo="$tmp/repo"
wt="$tmp/worktrees/job-1"
git init -b main "$repo" >/dev/null
git -C "$repo" config user.email "test@example.com"
git -C "$repo" config user.name "Test"
echo "a" > "$repo/a.txt"
git -C "$repo" add a.txt
git -C "$repo" commit -m "init" >/dev/null

vdggg_worktree_create "$repo" "vdggg/issue-99" "$wt" >/dev/null
[ -f "$wt/a.txt" ]
[ "$(git -C "$wt" rev-parse --abbrev-ref HEAD)" = "vdggg/issue-99" ]

# Idempotent second call
vdggg_worktree_create "$repo" "vdggg/issue-99" "$wt" >/dev/null

# Remove worktree while preserving branch
vdggg_worktree_remove "$repo" "$wt"
[ ! -d "$wt" ]
git -C "$repo" show-ref --verify --quiet "refs/heads/vdggg/issue-99"

echo "test-worktree OK"
