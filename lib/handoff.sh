#!/usr/bin/env bash
# VDGGG HANDOFF.md generator (1-minute human inspection summary).

vdggg_handoff_write() {
    local wt="$1" job_id="$2" status="$3" reason="$4" tasks_dir="$5"
    local out="$wt/HANDOFF.md"
    local branch diff_stat assumptions dead_ends

    branch=$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
    diff_stat=$(git -C "$wt" diff --stat HEAD~1..HEAD 2>/dev/null || git -C "$wt" status --short 2>/dev/null || true)

    assumptions="(none recorded)"
    if [ -f "$tasks_dir/assumptions.md" ] && [ -s "$tasks_dir/assumptions.md" ]; then
        assumptions=$(cat "$tasks_dir/assumptions.md")
    fi

    dead_ends="(none)"
    if [ -f "$tasks_dir/dead-ends.md" ] && [ -s "$tasks_dir/dead-ends.md" ]; then
        dead_ends=$(tail -n 30 "$tasks_dir/dead-ends.md")
    fi

    cat > "$out" <<EOF
# VDGGG Handoff Summary

- **Job ID**: \`$job_id\`
- **Status**: **$status**
- **Branch**: \`$branch\`
- **Reason / Note**: ${reason:-Completed}
- **Generated At**: $(date -u +"%Y-%m-%dT%H:%M:%SZ")

## Changed Files
\`\`\`text
${diff_stat:-(no diff)}
\`\`\`

## Assumptions Made (Two-Way Door Decisions)
$assumptions

## Dead Ends / Retries
\`\`\`text
$dead_ends
\`\`\`

## Next Action for Human
- If satisfied: inspect diff / Draft PR and merge.
- If not satisfied: delete branch \`$branch\`, or edit \`assumptions.md\` and re-run \`vdggg\`.
EOF
}
