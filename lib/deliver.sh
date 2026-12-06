#!/usr/bin/env bash
# VDGGG delivery layer: safe commit, non-main push, Draft PR creation / PR update.

vdggg_deliver_commit_if_dirty() {
    local wt="$1" msg="$2"
    if [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then
        git -C "$wt" add -A
        git -C "$wt" commit -m "$msg" >/dev/null
    fi
}

vdggg_deliver_finish() {
    local wt="$1" job_id="$2" kind="$3" number="$4" branch="$5" status="$6" reason="$7" tasks_dir="$8"
    local pr_url=""

    vdggg_handoff_write "$wt" "$job_id" "$status" "$reason" "$tasks_dir"
    vdggg_deliver_commit_if_dirty "$wt" "chore(vdggg): record handoff ($status) for $kind #$number"

    if [ "${VDGGG_SKIP_PUSH:-0}" = "1" ]; then
        printf '%s\n' "$pr_url"
        return 0
    fi

    # Physical double-check before pushing
    vdggg_guard_check_branch_safe "$branch" || return 1

    if git -C "$wt" remote get-url origin >/dev/null 2>&1; then
        git -C "$wt" push -u origin "$branch" >/dev/null 2>&1 || {
            echo "[vdggg-deliver] warning: git push failed for branch $branch" >&2
            printf '%s\n' "$pr_url"
            return 0
        }

        if [ "$status" = "DONE" ] && command -v gh >/dev/null 2>&1 && [ "${VDGGG_SKIP_PR:-0}" != "1" ]; then
            if [ "$kind" = "issue" ]; then
                pr_url=$(cd "$wt" && gh pr create --draft \
                    --title "fix: resolve issue #${number} (vdggg)" \
                    --body-file "$wt/HANDOFF.md" 2>/dev/null || true)
            elif [ "$kind" = "pr" ]; then
                (cd "$wt" && gh pr comment "$number" --body-file "$wt/HANDOFF.md" >/dev/null 2>&1) || true
                pr_url=$(cd "$wt" && gh pr view "$number" --json url -q .url 2>/dev/null || true)
            fi
        fi
    fi

    printf '%s\n' "$pr_url"
}
