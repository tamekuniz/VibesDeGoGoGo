#!/usr/bin/env bash
# VDGGG Harness Adapter: pi (non-interactive one-shot worker for local LLM / LM Studio).
set -euo pipefail

: "${VDGGG_WORKTREE:?VDGGG_WORKTREE is required}"
: "${VDGGG_PROMPT_FILE:?VDGGG_PROMPT_FILE is required}"
: "${VDGGG_OUTPUT_FILE:?VDGGG_OUTPUT_FILE is required}"

pi_bin="${VDGGG_PI_BIN:-pi}"
timeout_sec="${VDGGG_TIMEOUT_SEC:-600}"

command -v "$pi_bin" >/dev/null 2>&1 || {
    echo "vdggg-adapter-pi: pi binary not found ($pi_bin)" >&2
    exit 69
}

cd "$VDGGG_WORKTREE"

args=(--no-extensions --no-skills --tools read,bash,edit,write -p)
if [ -n "${VDGGG_MODEL:-}" ]; then
    args+=(--model "$VDGGG_MODEL")
fi

# Run with wall-clock timeout using python3 (portable on macOS without GNU coreutils).
python3 - "$timeout_sec" "$VDGGG_PROMPT_FILE" "$VDGGG_OUTPUT_FILE" "$pi_bin" "${args[@]}" <<'PY'
import subprocess, sys

timeout_s = int(sys.argv[1])
prompt_path = sys.argv[2]
out_path = sys.argv[3]
cmd = sys.argv[4:]

with open(prompt_path, "r", encoding="utf-8") as f:
    prompt_text = f.read()

try:
    proc = subprocess.run(
        cmd,
        input=prompt_text,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=timeout_s,
    )
    with open(out_path, "w", encoding="utf-8") as out:
        out.write(proc.stdout or "")
    sys.exit(proc.returncode)
except subprocess.TimeoutExpired as exc:
    with open(out_path, "w", encoding="utf-8") as out:
        if exc.stdout:
            out.write(exc.stdout if isinstance(exc.stdout, str) else exc.stdout.decode("utf-8", "replace"))
        out.write(f"\n[vdggg-adapter-pi] timed out after {timeout_s}s\n")
    sys.exit(124)
PY
