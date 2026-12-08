#!/usr/bin/env bash
# Test structured event logging and final REPORT.md generation.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$ROOT/lib/config.sh"
# shellcheck source=/dev/null
. "$ROOT/lib/job.sh"
# shellcheck source=/dev/null
. "$ROOT/lib/report.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-report.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

export VDGGG_STATE_DIR="$tmp/state"
export VDGGG_ADAPTER="mock"
wt="$tmp/wt"
tasks_dir="$wt/tasks/vdgg/t1"
mkdir -p "$tasks_dir"

printf '# Assumptions\n- Used default port 8080\n' > "$tasks_dir/assumptions.md"
printf '# Dead Ends\n- First test failed on null check\n' > "$tasks_dir/dead-ends.md"

job_id="issue-7-test"
vdggg_job_create "$job_id" "issue" "7" "$tmp/repo" "vdggg/issue-7" "$wt"

vdggg_event_log "$job_id" "INFO" "init" "Job started"
vdggg_event_log "$job_id" "FALLBACK" "plan" "Synthesized default T1 task" "missing headings"
vdggg_event_log "$job_id" "RETRY" "implement" "Test failed on attempt 1" "exit 1"
vdggg_event_log "$job_id" "WARN" "deliver" "git push skipped in local test"

rpt=$(vdggg_report_write "$job_id" "$wt" "DONE" "All checks passed" "$tasks_dir")
[ -f "$rpt" ]
[ -f "$wt/REPORT.md" ]

grep -q 'WARN\*\*: 1 | \*\*FALLBACK\*\*: 1 | \*\*RETRY\*\*: 1 | \*\*ERROR\*\*: 0' "$rpt"
grep -q 'Synthesized default T1 task' "$rpt"
grep -q 'Test failed on attempt 1' "$rpt"
grep -q 'Used default port 8080' "$rpt"
grep -q 'First test failed on null check' "$rpt"
[ "$(vdggg_job_get "$job_id" report_path)" = "$rpt" ]

echo "test-report OK"
