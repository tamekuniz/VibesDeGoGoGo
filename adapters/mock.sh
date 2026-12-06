#!/usr/bin/env bash
# VDGGG Harness Adapter: mock (deterministic offline test adapter).
# Behavior is controlled by VDGGG_MOCK_SCRIPT (a shell script executed inside VDGGG_WORKTREE).
set -euo pipefail

: "${VDGGG_WORKTREE:?VDGGG_WORKTREE is required}"
: "${VDGGG_PROMPT_FILE:?VDGGG_PROMPT_FILE is required}"
: "${VDGGG_OUTPUT_FILE:?VDGGG_OUTPUT_FILE is required}"

cd "$VDGGG_WORKTREE"

if [ -n "${VDGGG_MOCK_SCRIPT:-}" ] && [ -x "$VDGGG_MOCK_SCRIPT" ]; then
    "$VDGGG_MOCK_SCRIPT" > "$VDGGG_OUTPUT_FILE" 2>&1
    exit $?
fi

printf 'mock-ok stage=%s\n' "${VDGGG_STAGE:-unknown}" > "$VDGGG_OUTPUT_FILE"
exit 0
