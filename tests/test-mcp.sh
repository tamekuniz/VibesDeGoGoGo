#!/usr/bin/env bash
# Test the MCP server protocol (handshake, tool list, status call, input validation, no path leaks, VDGG tools).
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/vdggg-test-mcp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

job="issue-42-20260101-000000-123"
mkdir -p "$tmp/state/jobs/$job" "$tmp/secret" "$tmp/demo"
cat > "$tmp/state/jobs/$job/job.json" <<JSON
{"id":"$job","kind":"issue","number":"42","repo":"$tmp/demo","branch":"vdggg/issue-42",
 "worktree":"$HOME/private-wt","adapter":"mock","status":"DONE","stage":"done","pid":0,"retries":1,
 "pr_url":"https://example.test/pr/1","reason":"see $HOME/private-log"}
JSON
echo '{"id":"leaked"}' > "$tmp/secret/job.json"

cat > "$tmp/in.jsonl" <<JSON
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"vdggg_status","arguments":{}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"vdggg_status","arguments":{"job_id":"$job"}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"vdggg_status","arguments":{"job_id":"../../secret"}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"vdggg_status","arguments":{"job_id":"issue-1-20260101-000000-1"}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"vdggg_unknown","arguments":{}}}
{"jsonrpc":"2.0","id":8,"method":"nope"}
not json
[]
{"jsonrpc":"2.0","id":9,"method":"ping"}
JSON

mkdir -p "$tmp/vdgg/core"
cat > "$tmp/vdgg/core/vdgg-exec-dots.py" <<'PY'
TOOLS = [{"name": "vdgg_fake"}]
def call_tool(name, args):
    return f"{name} {args}", False
PY
echo '{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"vdgg_fake","arguments":{"a":1}}}' >> "$tmp/in.jsonl"

VDGGG_STATE_DIR="$tmp/state" VDGGG_CONFIG_FILE="$tmp/none" VDGG_REPO="$tmp/vdgg" VDGGG_MCP_REPOS="$tmp/demo" \
    python3 "$ROOT/mcp/server.py" < "$tmp/in.jsonl" > "$tmp/out.jsonl"

python3 - "$tmp/out.jsonl" "$job" "$HOME" <<'PY'
import json, sys
raw = open(sys.argv[1], encoding="utf-8").read()
job, home = sys.argv[2], sys.argv[3]
msgs = [json.loads(line) for line in raw.splitlines()]
r = {m["id"]: m for m in msgs if m.get("id") is not None}
assert sorted(r) == list(range(1, 11)), sorted(r)  # every request answered, notification ignored

assert r[1]["result"]["protocolVersion"] == "2025-06-18"
tools = r[2]["result"]["tools"]
read_only = {t["name"]: t["annotations"]["readOnlyHint"] for t in tools if "annotations" in t}
assert read_only == {"vdggg_status": True, "vdggg_list_repos": True, "vdggg_start_job": False,
                     "vdggg_get_report": True, "vdggg_get_diff": True}, read_only
assert tools[-1]["name"] == "vdgg_fake"
assert r[10]["result"]["content"][0]["text"] == "vdgg_fake {'a': 1}"

text = lambda i: r[i]["result"]["content"][0]["text"]
assert job in text(3) and "DONE" in text(3)
detail = json.loads(text(4))
assert detail["status"] == "DONE" and detail["retries"] == 1
assert not {"repo", "worktree", "pid"} & set(detail), detail
assert home not in raw, "home path leaked"

assert r[5]["result"]["isError"] and "leaked" not in raw
assert r[6]["result"]["isError"]
assert r[7]["error"]["code"] == -32602
assert r[8]["error"]["code"] == -32601
assert sorted(m["error"]["code"] for m in msgs if m.get("id") is None) == [-32700, -32600]
PY

echo "test-mcp OK"
