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
        printf '%s\n' "$dest"
        return 0
    fi

    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then
        git -C "$repo" worktree add "$dest" "$branch" >/dev/null
    elif git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
        git -C "$repo" worktree add -b "$branch" "$dest" "origin/$branch" >/dev/null
    else
        git -C "$repo" worktree add -b "$branch" "$dest" "$base_ref" >/dev/null
    fi
    printf '%s\n' "$dest"
}

vdggg_worktree_remove() {
    local repo="$1" dest="$2"
    [ -d "$dest" ] || return 0
    git -C "$repo" worktree remove --force "$dest" >/dev/null 2>&1 || rm -rf "$dest"
}
