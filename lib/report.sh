#!/usr/bin/env bash
# VDGGG structured event log & final REPORT.md generator.
# Concept: never stop on reversible issues, but record EVERY incident, fallback,
# retry, and assumption so the human gets a complete post-run report.

vdggg_events_file() {
    printf '%s/jobs/%s/events.jsonl\n' "$VDGGG_STATE_DIR" "$1"
}

vdggg_report_file() {
    printf '%s/jobs/%s/REPORT.md\n' "$VDGGG_STATE_DIR" "$1"
}

# Append one structured event line to events.jsonl.
# severity: INFO | WARN | RETRY | FALLBACK | ERROR | DECISION
vdggg_event_log() {
    local job_id="$1" severity="$2" stage="$3" summary="$4" detail="${5:-}"
    local file ts
    file=$(vdggg_events_file "$job_id")
    mkdir -p "$(dirname "$file")"
    ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    jq -cn \
        --arg ts "$ts" \
        --arg severity "$severity" \
        --arg stage "$stage" \
        --arg summary "$summary" \
        --arg detail "$detail" \
        '{ts: $ts, severity: $severity, stage: $stage, summary: $summary, detail: $detail}' >> "$file"
}

# Generate final REPORT.md in both job state dir and worktree (when worktree exists).
vdggg_report_write() {
    local job_id="$1" wt="$2" status="$3" reason="$4" tasks_dir="$5"
    local job_report wt_report events_file
    job_report=$(vdggg_report_file "$job_id")
    events_file=$(vdggg_events_file "$job_id")
    mkdir -p "$(dirname "$job_report")"

    local kind number branch adapter started_epoch now_epoch elapsed_s pr_url retries
    kind=$(vdggg_job_get "$job_id" kind 2>/dev/null || echo "unknown")
    number=$(vdggg_job_get "$job_id" number 2>/dev/null || echo "0")
    branch=$(vdggg_job_get "$job_id" branch 2>/dev/null || echo "unknown")
    adapter=$(vdggg_job_get "$job_id" adapter 2>/dev/null || echo "${VDGGG_ADAPTER:-unknown}")
    started_epoch=$(vdggg_job_get "$job_id" started_epoch 2>/dev/null || echo "0")
    pr_url=$(vdggg_job_get "$job_id" pr_url 2>/dev/null || echo "")
    retries=$(vdggg_job_get "$job_id" retries 2>/dev/null || echo "0")
    now_epoch=$(date -u +"%s")
    elapsed_s=0
    if [ -n "$started_epoch" ] && [ "$started_epoch" -gt 0 ] 2>/dev/null; then
        elapsed_s=$((now_epoch - started_epoch))
    fi

    local warn_cnt=0 retry_cnt=0 fallback_cnt=0 err_cnt=0
    local notable_md="(none — clean run)"
    local timeline_md="| (no events recorded) | - | - | - |"

    if [ -f "$events_file" ] && [ -s "$events_file" ]; then
        warn_cnt=$(jq -s '[.[] | select(.severity=="WARN")] | length' "$events_file")
        retry_cnt=$(jq -s '[.[] | select(.severity=="RETRY")] | length' "$events_file")
        fallback_cnt=$(jq -s '[.[] | select(.severity=="FALLBACK")] | length' "$events_file")
        err_cnt=$(jq -s '[.[] | select(.severity=="ERROR")] | length' "$events_file")

        local notable
        notable=$(jq -r 'select(.severity=="WARN" or .severity=="RETRY" or .severity=="FALLBACK" or .severity=="ERROR" or .severity=="DECISION") | "- **[\(.severity)]** `\(.stage)` (\(.ts)): \(.summary)" + (if (.detail | length) > 0 then " — " + (.detail | gsub("\n"; " ")) else "" end)' "$events_file")
        if [ -n "$notable" ]; then
            notable_md="$notable"
        fi

        timeline_md=$(jq -r '"| \(.ts) | \(.severity) | \(.stage) | \(.summary | gsub("\\|"; "/")) |"' "$events_file")
    fi

    local diff_stat="(no diff)"
    if [ -n "$wt" ] && [ -d "$wt" ]; then
        local d
        d=$(git -C "$wt" diff --stat HEAD~1..HEAD 2>/dev/null || git -C "$wt" status --short 2>/dev/null || true)
        [ -n "$d" ] && diff_stat="$d"
    fi

    local assumptions="(none recorded)"
    if [ -n "$tasks_dir" ] && [ -f "$tasks_dir/assumptions.md" ] && [ -s "$tasks_dir/assumptions.md" ]; then
        assumptions=$(cat "$tasks_dir/assumptions.md")
    fi

    local dead_ends="(none)"
    if [ -n "$tasks_dir" ] && [ -f "$tasks_dir/dead-ends.md" ] && [ -s "$tasks_dir/dead-ends.md" ]; then
        dead_ends=$(tail -n 40 "$tasks_dir/dead-ends.md")
    fi

    cat > "$job_report" <<EOF
# VDGGG Final Report

## 1. Summary
- **Job ID**: \`$job_id\`
- **Target**: \`$kind #$number\`
- **Final Status**: **$status**
- **Reason**: ${reason:-Completed}
- **Elapsed**: ${elapsed_s}s
- **Branch**: \`$branch\`
- **PR URL**: ${pr_url:-(local / not created)}
- **Adapter**: \`$adapter\` (model: \`${VDGGG_MODEL:-default}\`)
- **Task Retries**: $retries
- **Generated At**: $(date -u +"%Y-%m-%dT%H:%M:%SZ")

## 2. Incidents, Fallbacks & Non-Blocking Events
- **WARN**: $warn_cnt | **FALLBACK**: $fallback_cnt | **RETRY**: $retry_cnt | **ERROR**: $err_cnt

$notable_md

## 3. Event Timeline
| Time (UTC) | Severity | Stage | Event |
| :--- | :--- | :--- | :--- |
$timeline_md

## 4. Assumptions Made (Two-Way Door Decisions)
$assumptions

## 5. Dead Ends / Retry Details
\`\`\`text
$dead_ends
\`\`\`

## 6. Changed Files
\`\`\`text
$diff_stat
\`\`\`
EOF

    if [ -n "$wt" ] && [ -d "$wt" ]; then
        wt_report="$wt/REPORT.md"
        cp "$job_report" "$wt_report"
    fi

    vdggg_job_set "$job_id" report_path "$job_report" 2>/dev/null || true
    printf '%s\n' "$job_report"
}
