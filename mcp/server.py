#!/usr/bin/env python3
"""VDGGG MCP server (stdio). Lets an MCP client such as an OpenAI dot plan, start and review VDGGG jobs.

Jobs start only in repositories listed in VDGGG_MCP_REPOS. No tool takes a path or a shell command.
Also serves VDGG's request-queue tools when VDGG_REPO ships them (core/vdgg-exec-dots.py).
"""
import collections
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..")
VDGGG = os.path.join(ROOT, "bin", "vdggg")
PROTOCOLS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
# Must match vdggg_job_id_new (lib/job.sh). Also blocks path traversal into other job.json files.
JOB_ID = re.compile(r"(issue|pr)-[0-9]+-[0-9]{8}-[0-9]{6}-[0-9]+")
# Local paths and pids stay on this machine.
PUBLIC_KEYS = ("id", "kind", "number", "branch", "adapter", "status", "stage", "retries",
               "pr_url", "reason", "created_at", "updated_at")
MAX_PLAN = 100_000
DIFF_PAGE = 60_000

# tunnel-client passes its API key down; do not hand it to job workers.
os.environ.pop("CONTROL_PLANE_API_KEY", None)


class ToolError(Exception):
    """Shown to the MCP client."""


def config():
    """Read the owner's settings on every call, so allowlist edits apply without a restart."""
    script = '. "$1"; vdggg_load_config ""; printf "%s\\0" "$VDGG_REPO" "$VDGGG_STATE_DIR" "$VDGGG_MCP_REPOS"'
    out = subprocess.run(["bash", "-c", script, "_", os.path.join(ROOT, "lib", "config.sh")],
                         stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30, check=True).stdout
    vdgg_repo, state_dir, repos = out.split("\0")[:3]
    return vdgg_repo, state_dir, repos


def allowed_repos():
    """Map repository folder names to paths. Two folders with the same name are ambiguous: offer neither."""
    paths = {os.path.realpath(p) for p in config()[2].split(":") if p}
    names = collections.Counter(os.path.basename(p) for p in paths)
    return {os.path.basename(p): p for p in paths if names[os.path.basename(p)] == 1 and os.path.isdir(p)}


def run(*args):
    proc = subprocess.run([VDGGG, *args], stdin=subprocess.DEVNULL, capture_output=True, text=True,
                          errors="replace", timeout=90, start_new_session=True)
    if proc.returncode != 0:
        raise ToolError(proc.stderr.strip()[-2000:] or "vdggg failed.")
    return proc.stdout


def check_job_id(job_id):
    if not (isinstance(job_id, str) and JOB_ID.fullmatch(job_id)):
        raise ToolError("Invalid job_id. Call vdggg_status without job_id to list jobs.")
    return job_id


def read_jobs(only_allowed=True):
    """Return jobs, oldest first. Other repositories' jobs are invisible to the client."""
    root, repos, found = os.path.join(config()[1], "jobs"), allowed_repos().values(), []
    for name in os.listdir(root) if os.path.isdir(root) else []:
        try:
            with open(os.path.join(root, name, "job.json"), encoding="utf-8") as stream:
                job = json.load(stream)
        except (OSError, ValueError):
            continue  # not written yet, or not a job
        if JOB_ID.fullmatch(name) and (not only_allowed or os.path.realpath(job["repo"]) in repos):
            job["alive"] = is_alive(job["pid"])
            if job["status"] == "RUNNING" and not job["alive"]:
                job["status"] = "STOPPED"
            found.append(job)
    return sorted(found, key=lambda job: job.get("created_at", ""))


def is_alive(pid):
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return pid > 0


def find_job(args):
    job_id = check_job_id(args.get("job_id"))
    for job in read_jobs():
        if job["id"] == job_id:
            return job
    raise ToolError(f"Job not found in the allowed repositories: {job_id}")


def status(args):
    if args.get("job_id") is not None:
        return json.dumps({k: v for k, v in find_job(args).items() if k in PUBLIC_KEYS}, ensure_ascii=False, indent=2)
    recent = read_jobs()[-50:]
    keys = ("id", "status", "stage", "retries", "branch", "pr_url")
    return json.dumps([{k: job.get(k) for k in keys} for job in recent], ensure_ascii=False) if recent else "No jobs found."


def list_repos(args):
    names = sorted(allowed_repos())
    return json.dumps(names) if names else "No repositories are allowed. The owner must set VDGGG_MCP_REPOS."


def start_job(args):
    repos = allowed_repos()
    repo, kind, number, plan = (args.get(k) for k in ("repo", "kind", "number", "plan"))
    if not repos:
        raise ToolError("Starting jobs is off. The owner must list repositories in VDGGG_MCP_REPOS.")
    if not isinstance(repo, str) or repo not in repos:
        raise ToolError(f"Repository is not allowed: {repo}. Allowed: {', '.join(sorted(repos))}")
    if kind not in ("issue", "pr"):
        raise ToolError("kind must be issue or pr.")
    if type(number) is not int or number < 1:
        raise ToolError("number must be a positive integer.")
    if not isinstance(plan, str) or len(plan) > MAX_PLAN or not re.search(r"^## T[0-9]+", plan, re.M):
        raise ToolError(f"plan must be Markdown with ## T1: ... task headings, up to {MAX_PLAN} characters.")
    visible = [job["id"] for job in read_jobs()]
    for job in read_jobs(only_allowed=False):
        if job["alive"] and job["status"] in ("QUEUED", "RUNNING"):
            name = job["id"] if job["id"] in visible else "a job in another repository"
            raise ToolError(f"Another job is running: {name}. Wait for it to finish.")
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".md") as stream:
        stream.write(plan.rstrip("\n") + "\n")
        stream.flush()
        out = run(kind, str(number), "--repo", repos[repo], "--plan", stream.name)
    return json.dumps({"job_id": re.search(r"job_id : (\S+)", out).group(1), "status": "started"})


def get_report(args):
    return run("report", find_job(args)["id"])


def get_diff(args):
    offset = args.get("offset", 0)
    if type(offset) is not int or offset < 0:
        raise ToolError("offset must be 0 or a positive integer.")
    diff = run("diff", find_job(args)["id"])
    end = min(offset + DIFF_PAGE, len(diff))
    more = f"; continue with offset={end}" if end < len(diff) else ""
    return f"[characters {min(offset, end)}-{end} of {len(diff)}{more}]\n{diff[offset:end]}"


def tool(name, title, description, properties, required=(), read_only=True):
    return {"name": name, "title": title, "description": description,
            "inputSchema": {"type": "object", "properties": properties, "required": list(required),
                            "additionalProperties": False},
            # Starting a job pushes a branch and opens a Draft PR on GitHub.
            "annotations": {"readOnlyHint": read_only, "destructiveHint": False, "openWorldHint": not read_only}}


JOB = {"type": "string", "description": "Job ID from vdggg_start_job or the job list."}
HANDLERS = {"vdggg_status": status, "vdggg_list_repos": list_repos, "vdggg_start_job": start_job,
            "vdggg_get_report": get_report, "vdggg_get_diff": get_diff}
TOOLS = [
    tool("vdggg_status", "VDGGG job status",
         "List the 50 most recent VDGGG coding jobs, or show one job's details when job_id is given. Read-only.", {"job_id": JOB}),
    tool("vdggg_list_repos", "VDGGG repositories", "List the repositories where jobs may be started. Read-only.", {}),
    tool("vdggg_start_job", "Start a VDGGG job",
         "Start one background coding job from your plan. It works in an isolated git worktree, runs the "
         "repository's tests, pushes its own branch and opens a Draft PR. Use kind=issue to "
         "implement a GitHub issue. Use kind=pr to send an existing PR back, with your review findings as tasks. "
         "Only one job runs at a time.",
         {"repo": {"type": "string", "description": "Name from vdggg_list_repos."},
          "kind": {"type": "string", "enum": ["issue", "pr"]},
          "number": {"type": "integer", "minimum": 1, "description": "GitHub issue or PR number."},
          "plan": {"type": "string", "description": "Markdown task list. Give each small task a '## T1: ...' heading "
                   "with the files to change and the expected behavior."}},
         ("repo", "kind", "number", "plan"), read_only=False),
    tool("vdggg_get_report", "VDGGG job report",
         "Read a finished job's report: result, retries, assumptions and failures. Read-only.",
         {"job_id": JOB}, ("job_id",)),
    tool("vdggg_get_diff", "VDGGG job diff", "Read the code a job changed, for review. Read-only.",
         {"job_id": JOB, "offset": {"type": "integer", "minimum": 0, "description": "Start character for long diffs."}},
         ("job_id",)),
]
INSTRUCTIONS = ("VDGGG runs coding jobs on the owner's Mac. Read the issue, write a plan, call vdggg_start_job, and poll "
                "vdggg_status. When the job is DONE, review it with vdggg_get_diff and vdggg_get_report. If it needs "
                "fixes, start a kind=pr job with the findings as tasks. Merging is the owner's decision.")


def load_vdgg_tools():
    """Return VDGG's dots module, or None when this VDGG version has none."""
    path = os.path.join(config()[0], "core", "vdgg-exec-dots.py")
    if not os.path.isfile(path):
        return None
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("vdgg_exec_dots", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class RpcError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def call_tool(name, args):
    """Return (text, is_error)."""
    if name not in HANDLERS:
        return VDGG.call_tool(name, args)
    try:
        text, is_error = HANDLERS[name](args), False
    except ToolError as exc:
        text, is_error = str(exc), True
    except (OSError, subprocess.SubprocessError) as exc:
        print(f"vdggg-mcp: {exc}", file=sys.stderr)
        text, is_error = "vdggg could not run.", True
    return text.replace(os.path.expanduser("~"), "~"), is_error


def handle(method, params):
    if method == "initialize":
        asked = params.get("protocolVersion")
        return {
            "protocolVersion": asked if asked in PROTOCOLS else PROTOCOLS[0],
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "vdggg", "version": "0.2.0"},
            "instructions": INSTRUCTIONS,
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": ALL_TOOLS}
    if method == "tools/call":
        args = params.get("arguments") or {}
        if params.get("name") not in [t["name"] for t in ALL_TOOLS] or not isinstance(args, dict):
            raise RpcError(-32602, "Unknown tool or invalid arguments")
        text, is_error = call_tool(params["name"], args)
        return {"content": [{"type": "text", "text": text}], "isError": is_error}
    raise RpcError(-32601, "Method not found")


def respond(line):
    """Return the JSON-RPC response for one input line, or None for notifications."""
    try:
        msg = json.loads(line)
    except ValueError:
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}}
    if not isinstance(msg, dict) or not isinstance(msg.get("params", {}), dict):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request"}}
    if "id" not in msg:
        return None
    reply = {"jsonrpc": "2.0", "id": msg["id"]}
    try:
        reply["result"] = handle(msg.get("method"), msg.get("params", {}))
    except RpcError as exc:
        reply["error"] = {"code": exc.code, "message": str(exc)}
    except Exception as exc:  # keep serving; details stay in the local stderr log
        print(f"vdggg-mcp: {exc!r}", file=sys.stderr)
        reply["error"] = {"code": -32603, "message": "Internal error"}
    return reply


if __name__ == "__main__":
    VDGG = load_vdgg_tools()
    ALL_TOOLS = TOOLS + (VDGG.TOOLS if VDGG else [])
    # ponytail: one request at a time; every call returns quickly. Use threads once a tool can block.
    for raw in sys.stdin:
        if raw.strip():
            out = respond(raw)
            if out is not None:
                print(json.dumps(out), flush=True)
