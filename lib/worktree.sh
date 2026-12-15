#!/usr/bin/env bash
# VDGGG git worktree isolation manager.

vdggg_worktree_path() {
    local job_id="$1"
    printf '%s/worktrees/%s\n' "$VDGGG_STATE_DIR" "$job_id"
}

vdggg_worktree_create() {
    local repo="$1" branch="$2" dest="$3" base_ref="${4:-HEAD}"
    mkdir -p "$(dirname "$dest")"

    if [ -d "$dest/.git" ] || [ -f "$dest/.git" ]; then
        if [ "$(git -C "$dest" branch --show-current)" != "$branch" ]; then
            echo "vdggg-worktree: $dest is no longer on $branch; a newer job took the branch over" >&2
            return 1
        fi
        printf '%s\n' "$dest"
        return 0
    fi

    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then
        git -C "$repo" worktree add "$dest" "$branch" >/dev/null || return 1
    elif git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
        git -C "$repo" worktree add -b "$branch" "$dest" "origin/$branch" >/dev/null || return 1
    else
        git -C "$repo" worktree add -b "$branch" "$dest" "$base_ref" >/dev/null || return 1
    fi
    printf '%s\n' "$dest"
}

# Bring a PR's local branch up to date with origin. Refuse when the two have diverged.
vdggg_worktree_sync_pr_branch() {
    local repo="$1" branch="$2" remote="refs/remotes/origin/$2"
    git -C "$repo" fetch --quiet origin "+refs/heads/$branch:$remote" || return 1
    git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" || return 0
    if git -C "$repo" merge-base --is-ancestor "$branch" "$remote"; then
        # Fails when the branch is checked out elsewhere, which is what we want.
        git -C "$repo" branch --quiet --force "$branch" "$remote"
    elif ! git -C "$repo" merge-base --is-ancestor "$remote" "$branch"; then
        echo "vdggg-worktree: local $branch and origin/$branch have diverged" >&2
        return 1
    fi
}

# Detach finished VDGGG worktrees that still hold $branch, so a follow-up job can check it out.
vdggg_worktree_release_branch() {
    local repo="$1" branch="$2" f wt
    for f in "$VDGGG_STATE_DIR"/jobs/*/job.json; do
        [ -f "$f" ] || continue
        wt=$(jq -r '.worktree' "$f")
        [ "$(jq -r '.repo' "$f")" = "$repo" ] && [ -d "$wt" ] || continue
        [ "$(git -C "$wt" branch --show-current 2>/dev/null)" = "$branch" ] || continue
        if vdggg_job_is_alive "$(jq -r '.pid // 0' "$f")"; then
            echo "vdggg: branch $branch is in use by running job $(jq -r '.id' "$f")" >&2
            return 1
        fi
        git -C "$wt" checkout --quiet --detach
    done
}

vdggg_worktree_remove() {
    local repo="$1" dest="$2"
    [ -d "$dest" ] || return 0
    git -C "$repo" worktree remove --force "$dest" >/dev/null 2>&1 || rm -rf "$dest"
}
