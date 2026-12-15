#!/usr/bin/env bash
# VDGGG physical safety guards (irreversible op blocker) & circuit breakers.

vdggg_guard_check_branch_safe() {
    local branch="$1"
    case "$branch" in
        main|master|refs/heads/main|refs/heads/master)
            echo "vdggg-guard: BLOCKED irreversible push/target on protected branch: $branch" >&2
            return 1
            ;;
    esac
    return 0
}

# Install a worktree-local pre-push hook without touching the main repo's hooks.
vdggg_guard_install_hooks() {
    local repo="$1" wt="$2"
    local hooks_dir="$wt/.vdggg-hooks"
    mkdir -p "$hooks_dir"

    cat > "$hooks_dir/pre-push" <<'EOF'
#!/usr/bin/env bash
# VDGGG physical guard: block pushes to main/master and any non-fast-forward (force) push.
set -euo pipefail

zero="0000000000000000000000000000000000000000"
while read -r local_ref local_sha remote_ref remote_sha; do
    [ -n "${remote_ref:-}" ] || continue
    case "$remote_ref" in
        refs/heads/main|refs/heads/master)
            echo "vdggg-guard: BLOCKED push to protected branch ($remote_ref)" >&2
            exit 1
            ;;
    esac
    if [ "$local_sha" = "$zero" ]; then
        echo "vdggg-guard: BLOCKED remote branch deletion ($remote_ref)" >&2
        exit 1
    fi
    if [ "$remote_sha" != "$zero" ]; then
        if ! git merge-base --is-ancestor "$remote_sha" "$local_sha" 2>/dev/null; then
            echo "vdggg-guard: BLOCKED non-fast-forward / force push to $remote_ref" >&2
            exit 1
        fi
    fi
done
exit 0
EOF
    chmod +x "$hooks_dir/pre-push"

    git -C "$repo" config extensions.worktreeConfig true
    git -C "$wt" config --worktree core.hooksPath "$hooks_dir"

    # Keep .vdggg-hooks ignored. Git reads info/exclude from the common dir, not from the worktree's own dir.
    local exclude_file
    exclude_file=$(git -C "$wt" rev-parse --git-path info/exclude)
    case "$exclude_file" in
        /*) ;;
        *) exclude_file="$wt/$exclude_file" ;;
    esac
    mkdir -p "$(dirname "$exclude_file")"
    if ! grep -qxF '.vdggg-hooks/' "$exclude_file" 2>/dev/null; then
        printf '.vdggg-hooks/\n' >> "$exclude_file"
    fi
}

# Circuit breaker: return non-zero if job exceeded VDGGG_MAX_JOB_MINUTES.
vdggg_guard_check_time_budget() {
    local started_epoch="$1" max_minutes="${2:-$VDGGG_MAX_JOB_MINUTES}"
    [ -n "$max_minutes" ] && [ "$max_minutes" -gt 0 ] 2>/dev/null || return 0
    local now elapsed limit
    now=$(date -u +"%s")
    elapsed=$((now - started_epoch))
    limit=$((max_minutes * 60))
    if [ "$elapsed" -ge "$limit" ]; then
        echo "vdggg-guard: time budget exceeded (${elapsed}s >= ${limit}s)" >&2
        return 1
    fi
    return 0
}
