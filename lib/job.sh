#!/usr/bin/env bash
# VDGGG job state persistence (JSON files under $VDGGG_STATE_DIR/jobs/<id>).

vdggg_now_iso() {
    date -u +"%Y-%m-%dT%H:%M:%SZ"
}

vdggg_now_epoch() {
    date -u +"%s"
}

vdggg_job_id_new() {
    local kind="$1" num="$2"
    printf '%s-%s-%s-%s\n' "$kind" "$num" "$(date -u +"%Y%m%d-%H%M%S")" "$$"
}

vdggg_job_dir() {
    printf '%s/jobs/%s\n' "$VDGGG_STATE_DIR" "$1"
}

vdggg_job_file() {
    printf '%s/jobs/%s/job.json\n' "$VDGGG_STATE_DIR" "$1"
}

vdggg_job_log() {
    printf '%s/jobs/%s/run.log\n' "$VDGGG_STATE_DIR" "$1"
}

vdggg_job_create() {
    local id="$1" kind="$2" number="$3" repo="$4" branch="$5" worktree="$6"
    local dir file now_iso now_ep
    dir=$(vdggg_job_dir "$id")
    file=$(vdggg_job_file "$id")
    mkdir -p "$dir"
    now_iso=$(vdggg_now_iso)
    now_ep=$(vdggg_now_epoch)
    jq -n \
        --arg id "$id" \
        --arg kind "$kind" \
        --arg number "$number" \
        --arg repo "$repo" \
        --arg branch "$branch" \
        --arg worktree "$worktree" \
        --arg adapter "$VDGGG_ADAPTER" \
        --arg status "QUEUED" \
        --arg stage "init" \
        --arg created_at "$now_iso" \
        --arg updated_at "$now_iso" \
        --argjson started_epoch "$now_ep" \
        '{
            id: $id,
            kind: $kind,
            number: $number,
            repo: $repo,
            branch: $branch,
            worktree: $worktree,
            adapter: $adapter,
            status: $status,
            stage: $stage,
            pid: 0,
            retries: 0,
            pr_url: "",
            report_path: "",
            reason: "",
            created_at: $created_at,
            updated_at: $updated_at,
            started_epoch: $started_epoch
        }' > "$file"
}

vdggg_job_set() {
    local id="$1" key="$2" val="$3"
    local file tmp now_iso
    file=$(vdggg_job_file "$id")
    [ -f "$file" ] || return 1
    tmp="${file}.tmp.$$"
    now_iso=$(vdggg_now_iso)
    jq --arg k "$key" --arg v "$val" --arg ts "$now_iso" \
        '.[$k] = $v | .updated_at = $ts' "$file" > "$tmp" && mv "$tmp" "$file"
}

vdggg_job_set_num() {
    local id="$1" key="$2" val="$3"
    local file tmp now_iso
    file=$(vdggg_job_file "$id")
    [ -f "$file" ] || return 1
    tmp="${file}.tmp.$$"
    now_iso=$(vdggg_now_iso)
    jq --arg k "$key" --argjson v "$val" --arg ts "$now_iso" \
        '.[$k] = $v | .updated_at = $ts' "$file" > "$tmp" && mv "$tmp" "$file"
}

vdggg_job_get() {
    local id="$1" key="$2"
    local file
    file=$(vdggg_job_file "$id")
    [ -f "$file" ] || return 1
    jq -r --arg k "$key" '.[$k] // empty' "$file"
}

vdggg_job_is_alive() {
    local pid="$1"
    [ -n "$pid" ] && [ "$pid" -gt 0 ] 2>/dev/null && kill -0 "$pid" 2>/dev/null
}

# Stop a job's runner and every worker process below it.
vdggg_job_kill_tree() {
    local pid="$1" children child
    children=$(pgrep -P "$pid" || true)
    kill "$pid" 2>/dev/null || true
    for child in $children; do
        vdggg_job_kill_tree "$child"
    done
}

# Print what a job changed, without VDGGG's own records.
vdggg_job_diff() {
    local id="$1" wt base
    wt=$(vdggg_job_get "$id" worktree) || { echo "vdggg: job not found: $id" >&2; return 1; }
    base=$(vdggg_job_get "$id" base_sha)
    if [ -z "$base" ] || [ ! -d "$wt" ]; then
        echo "vdggg: no diff available yet for $id" >&2
        return 1
    fi
    git -C "$wt" diff --no-color --no-ext-diff "$base" -- . \
        ':(exclude)tasks/vdgg' ':(exclude).codex' ':(exclude)HANDOFF.md' ':(exclude)REPORT.md'
}

vdggg_job_print_status() {
    local target_id="${1:-}"
    local jobs_root="$VDGGG_STATE_DIR/jobs"
    if [ -n "$target_id" ]; then
        local f
        f=$(vdggg_job_file "$target_id")
        if [ ! -f "$f" ]; then
            echo "vdggg: job not found: $target_id" >&2
            return 1
        fi
        jq '.' "$f"
        return 0
    fi
    if [ ! -d "$jobs_root" ]; then
        echo "No jobs found."
        return 0
    fi
    printf '%-30s %-12s %-14s %-8s %s\n' "JOB_ID" "STATUS" "STAGE" "RETRIES" "BRANCH"
    local f id st stage ret br pid
    for f in "$jobs_root"/*/job.json; do
        [ -f "$f" ] || continue
        id=$(jq -r '.id' "$f")
        st=$(jq -r '.status' "$f")
        stage=$(jq -r '.stage' "$f")
        ret=$(jq -r '.retries' "$f")
        br=$(jq -r '.branch' "$f")
        pid=$(jq -r '.pid // 0' "$f")
        if [ "$st" = "RUNNING" ] && ! vdggg_job_is_alive "$pid"; then
            st="STOPPED"
        fi
        printf '%-30s %-12s %-14s %-8s %s\n' "$id" "$st" "$stage" "$ret" "$br"
    done
}
