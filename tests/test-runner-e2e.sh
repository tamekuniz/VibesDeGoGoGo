#!/usr/bin/env bash
# End-to-end deterministic test of outer-driven runner with real git + real vdgg-loop.sh + mock adapter.
# Covers 3 scenarios:
#   1. Happy path -> DONE + HANDOFF.md + pushed branch + Draft PR
#   2. Failure then self-heal retry -> dead-ends.md recorded -> DONE
#   3. Persistent failure -> circuit breaker -> NEEDS_HUMAN (no infinite loop)
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VDGG_REPO="${VDGG_REPO:-$HOME/Project/tamekuniz/VibesDeGoGo}"
[ -f "$VDGG_REPO/lmstudio/skills/vibesdegogolmstudio/scripts/vdgg-loop.sh" ] || {
    echo "SKIP: VDGG_REPO not found at $VDGG_REPO" >&2
    exit 1
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-e2e.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Mock gh CLI
mock_bin="$tmp/bin"
mkdir -p "$mock_bin"
cat > "$mock_bin/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "api" ] && [ "$2" = "user" ]; then
    echo "jonji"
    exit 0
fi
if [ "$1" = "issue" ] && [ "$2" = "view" ]; then
    num="$3"
    cat <<JSON
{"number":$num,"title":"Fix calculator","body":"Make value.txt equal 42","author":{"login":"jonji"},"url":"https://github.com/jonji/demo/issues/$num","comments":[]}
JSON
    exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "create" ]; then
    echo "https://github.com/jonji/demo/pull/101"
    exit 0
fi
exit 0
EOF
chmod +x "$mock_bin/gh"
export PATH="$mock_bin:$PATH"

setup_target_repo() {
    local name="$1"
    local bare="$tmp/${name}-origin.git"
    local repo="$tmp/${name}-repo"
    git init --bare -b main "$bare" >/dev/null
    git init -b main "$repo" >/dev/null
    git -C "$repo" config user.email "test@example.com"
    git -C "$repo" config user.name "Test"
    git -C "$repo" remote add origin "$bare"
    mkdir -p "$repo/tests"
    echo "0" > "$repo/value.txt"
    cat > "$repo/tests/run-all.sh" <<'SH'
#!/usr/bin/env bash
val=$(cat value.txt)
[ "$val" = "42" ] || { echo "expected 42, got $val" >&2; exit 1; }
SH
    chmod +x "$repo/tests/run-all.sh"
    git -C "$repo" add -A
    git -C "$repo" commit -m "initial broken state" >/dev/null
    git -C "$repo" push -u origin main >/dev/null 2>&1
    printf '%s\n' "$repo"
}

# --- Scenario 1: Happy path ---
repo1=$(setup_target_repo "s1")
mock1="$tmp/mock1.sh"
cat > "$mock1" <<'EOF'
#!/usr/bin/env bash
[ "${VDGG_HOOK_BYPASS:-}" = "1" ] || { echo "FAIL: VDGG_HOOK_BYPASS=1 must be set" >&2; exit 99; }
if [ "${VDGGG_STAGE:-}" = "implement" ]; then
    echo "42" > value.txt
fi
echo "mock1 ok"
EOF
chmod +x "$mock1"

state1="$tmp/state1"
VDGG_REPO="$VDGG_REPO" \
VDGGG_STATE_DIR="$state1" \
VDGGG_ADAPTER="mock" \
VDGGG_MOCK_SCRIPT="$mock1" \
VDGGG_NOTIFY=0 \
VDGGG_AUTO_START_LMS=0 \
VDGGG_USE_KEEPALIVE_RELAY=0 \
    "$ROOT/bin/vdggg" issue 1 --repo "$repo1" --fg >/dev/null || {
        echo "--- scenario 1 failed; run.log ---" >&2
        cat "$state1"/jobs/*/run.log >&2 || true
        exit 1
    }

job1_json=$(ls "$state1"/jobs/*/job.json | head -1)
[ "$(jq -r '.status' "$job1_json")" = "DONE" ]
[ "$(jq -r '.pr_url' "$job1_json")" = "https://github.com/jonji/demo/pull/101" ]
wt1=$(jq -r '.worktree' "$job1_json")
job1_id=$(jq -r '.id' "$job1_json")
[ -f "$wt1/HANDOFF.md" ]
[ -f "$wt1/REPORT.md" ]
[ "$(cat "$wt1/value.txt")" = "42" ]
VDGGG_STATE_DIR="$state1" "$ROOT/bin/vdggg" report "$job1_id" | grep -q 'VDGGG Final Report'

# --- Scenario 2: Fail once -> self-heal on 2nd attempt -> DONE ---
repo2=$(setup_target_repo "s2")
mock2="$tmp/mock2.sh"
cat > "$mock2" <<'EOF'
#!/usr/bin/env bash
if [ "${VDGGG_STAGE:-}" = "implement" ]; then
    cfile=".mock-attempt"
    n=0
    [ -f "$cfile" ] && n=$(cat "$cfile")
    n=$((n + 1))
    echo "$n" > "$cfile"
    if [ "$n" -eq 1 ]; then
        echo "99" > value.txt
    else
        echo "42" > value.txt
        rm -f "$cfile"
    fi
fi
echo "mock2 ok"
EOF
chmod +x "$mock2"

state2="$tmp/state2"
VDGG_REPO="$VDGG_REPO" \
VDGGG_STATE_DIR="$state2" \
VDGGG_ADAPTER="mock" \
VDGGG_MOCK_SCRIPT="$mock2" \
VDGGG_MAX_RETRIES_PER_TASK=3 \
VDGGG_NOTIFY=0 \
VDGGG_AUTO_START_LMS=0 \
VDGGG_USE_KEEPALIVE_RELAY=0 \
    "$ROOT/bin/vdggg" issue 2 --repo "$repo2" --fg >/dev/null

job2_json=$(ls "$state2"/jobs/*/job.json | head -1)
job2_id=$(jq -r '.id' "$job2_json")
[ "$(jq -r '.status' "$job2_json")" = "DONE" ]
[ "$(jq -r '.retries' "$job2_json")" = "1" ]
VDGGG_STATE_DIR="$state2" "$ROOT/bin/vdggg" report "$job2_id" | grep -q 'RETRY'
VDGGG_STATE_DIR="$state2" "$ROOT/bin/vdggg" report "$job2_id" | grep -q 'FALLBACK'

# --- Scenario 3: Persistent failure -> NEEDS_HUMAN circuit breaker ---
repo3=$(setup_target_repo "s3")
mock3="$tmp/mock3.sh"
cat > "$mock3" <<'EOF'
#!/usr/bin/env bash
if [ "${VDGGG_STAGE:-}" = "implement" ]; then
    echo "still-broken" > value.txt
fi
echo "mock3 fail"
EOF
chmod +x "$mock3"

state3="$tmp/state3"
if VDGG_REPO="$VDGG_REPO" \
    VDGGG_STATE_DIR="$state3" \
    VDGGG_ADAPTER="mock" \
    VDGGG_MOCK_SCRIPT="$mock3" \
    VDGGG_MAX_RETRIES_PER_TASK=2 \
    VDGGG_NOTIFY=0 \
    VDGGG_AUTO_START_LMS=0 \
    VDGGG_USE_KEEPALIVE_RELAY=0 \
    "$ROOT/bin/vdggg" issue 3 --repo "$repo3" --fg >/dev/null 2>&1; then
    echo "FAIL: scenario 3 should exit non-zero on NEEDS_HUMAN" >&2
    exit 1
fi

job3_json=$(ls "$state3"/jobs/*/job.json | head -1)
[ "$(jq -r '.status' "$job3_json")" = "NEEDS_HUMAN" ]
[ "$(jq -r '.retries' "$job3_json")" = "2" ]
wt3=$(jq -r '.worktree' "$job3_json")
job3_id=$(jq -r '.id' "$job3_json")
[ -f "$wt3/HANDOFF.md" ]
[ -f "$wt3/REPORT.md" ]
VDGGG_STATE_DIR="$state3" "$ROOT/bin/vdggg" report "$job3_id" | grep -q 'NEEDS_HUMAN'
VDGGG_STATE_DIR="$state3" "$ROOT/bin/vdggg" report "$job3_id" | grep -q 'ERROR'

echo "test-runner-e2e OK (all 3 scenarios passed)"
