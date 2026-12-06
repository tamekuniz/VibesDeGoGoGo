#!/usr/bin/env bash
# Test pi adapter contract (arg passing, output capture, timeout -> exit 124).
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-pi.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

fake_pi="$tmp/fake-pi"
cat > "$fake_pi" <<'EOF'
#!/usr/bin/env bash
if [ "${FAKE_PI_SLEEP:-0}" = "1" ]; then
    sleep 5
    exit 0
fi
prompt=$(cat)
printf 'ARGS=%s\nPROMPT=%s\n' "$*" "$prompt"
EOF
chmod +x "$fake_pi"

echo "Fix bug X" > "$tmp/prompt.md"

# 1. Normal execution
VDGGG_PI_BIN="$fake_pi" \
VDGGG_WORKTREE="$tmp" \
VDGGG_PROMPT_FILE="$tmp/prompt.md" \
VDGGG_OUTPUT_FILE="$tmp/out.txt" \
VDGGG_TIMEOUT_SEC=10 \
VDGGG_MODEL="qwen-local" \
    "$ROOT/adapters/pi.sh"

grep -q -- '--model qwen-local' "$tmp/out.txt"
grep -q 'PROMPT=Fix bug X' "$tmp/out.txt"

# 2. Timeout -> exit 124
rc=0
FAKE_PI_SLEEP=1 \
VDGGG_PI_BIN="$fake_pi" \
VDGGG_WORKTREE="$tmp" \
VDGGG_PROMPT_FILE="$tmp/prompt.md" \
VDGGG_OUTPUT_FILE="$tmp/timeout.txt" \
VDGGG_TIMEOUT_SEC=1 \
    "$ROOT/adapters/pi.sh" || rc=$?

[ "$rc" -eq 124 ] || { echo "FAIL: expected exit 124 on timeout, got $rc" >&2; exit 1; }
grep -q 'timed out' "$tmp/timeout.txt"

echo "test-adapter-pi OK"
