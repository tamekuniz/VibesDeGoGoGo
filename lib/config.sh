#!/usr/bin/env bash
# VDGGG configuration loader.
# Precedence: explicit env vars > repo .vdggg.env > ~/.config/vdggg/config.env > defaults.

vdggg_load_config() {
    local target_repo="${1:-}"

    # Snapshot caller-provided env overrides so config files do not clobber them.
    local _env_vdgg_repo="${VDGG_REPO:-}"
    local _env_state_dir="${VDGGG_STATE_DIR:-}"
    local _env_adapter="${VDGGG_ADAPTER:-}"
    local _env_model="${VDGGG_MODEL:-}"
    local _env_api_base="${VDGGG_API_BASE:-}"
    local _env_max_retries="${VDGGG_MAX_RETRIES_PER_TASK:-}"
    local _env_max_minutes="${VDGGG_MAX_JOB_MINUTES:-}"
    local _env_timeout="${VDGGG_WORKER_TIMEOUT_SEC:-}"
    local _env_auto_lms="${VDGGG_AUTO_START_LMS:-}"
    local _env_use_relay="${VDGGG_USE_KEEPALIVE_RELAY:-}"
    local _env_relay_port="${VDGGG_RELAY_PORT:-}"
    local _env_upstream="${VDGGG_LMS_UPSTREAM:-}"
    local _env_notify="${VDGGG_NOTIFY:-}"
    local _env_task_size="${VDGGG_TASK_SIZE:-}"
    local _env_allow_ext="${VDGGG_ALLOW_EXTERNAL:-}"
    local _env_mcp_repos="${VDGGG_MCP_REPOS:-}"

    # Defaults
    VDGG_REPO="$HOME/Project/tamekuniz/VibesDeGoGo"
    VDGGG_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/vdggg"
    VDGGG_ADAPTER="pi"
    VDGGG_MODEL=""
    VDGGG_API_BASE=""
    VDGGG_MAX_RETRIES_PER_TASK=5
    VDGGG_MAX_JOB_MINUTES=45
    VDGGG_WORKER_TIMEOUT_SEC=600
    VDGGG_AUTO_START_LMS=1
    VDGGG_USE_KEEPALIVE_RELAY=1
    VDGGG_RELAY_PORT=8077
    VDGGG_LMS_UPSTREAM="http://127.0.0.1:1234"
    VDGGG_NOTIFY=1
    VDGGG_TASK_SIZE=3
    VDGGG_ALLOW_EXTERNAL=0
    VDGGG_MCP_REPOS=""

    local global_cfg="${VDGGG_CONFIG_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/vdggg/config.env}"
    if [ -f "$global_cfg" ]; then
        # shellcheck source=/dev/null
        . "$global_cfg"
    fi

    if [ -n "$target_repo" ] && [ -f "$target_repo/.vdggg.env" ]; then
        # shellcheck source=/dev/null
        . "$target_repo/.vdggg.env"
    fi

    # Restore explicit caller env vars
    [ -n "$_env_vdgg_repo" ] && VDGG_REPO="$_env_vdgg_repo"
    [ -n "$_env_state_dir" ] && VDGGG_STATE_DIR="$_env_state_dir"
    [ -n "$_env_adapter" ] && VDGGG_ADAPTER="$_env_adapter"
    [ -n "$_env_model" ] && VDGGG_MODEL="$_env_model"
    [ -n "$_env_api_base" ] && VDGGG_API_BASE="$_env_api_base"
    [ -n "$_env_max_retries" ] && VDGGG_MAX_RETRIES_PER_TASK="$_env_max_retries"
    [ -n "$_env_max_minutes" ] && VDGGG_MAX_JOB_MINUTES="$_env_max_minutes"
    [ -n "$_env_timeout" ] && VDGGG_WORKER_TIMEOUT_SEC="$_env_timeout"
    [ -n "$_env_auto_lms" ] && VDGGG_AUTO_START_LMS="$_env_auto_lms"
    [ -n "$_env_use_relay" ] && VDGGG_USE_KEEPALIVE_RELAY="$_env_use_relay"
    [ -n "$_env_relay_port" ] && VDGGG_RELAY_PORT="$_env_relay_port"
    [ -n "$_env_upstream" ] && VDGGG_LMS_UPSTREAM="$_env_upstream"
    [ -n "$_env_notify" ] && VDGGG_NOTIFY="$_env_notify"
    [ -n "$_env_task_size" ] && VDGGG_TASK_SIZE="$_env_task_size"
    [ -n "$_env_allow_ext" ] && VDGGG_ALLOW_EXTERNAL="$_env_allow_ext"
    [ -n "$_env_mcp_repos" ] && VDGGG_MCP_REPOS="$_env_mcp_repos"

    export VDGG_REPO VDGGG_STATE_DIR VDGGG_ADAPTER VDGGG_MODEL VDGGG_API_BASE \
        VDGGG_MAX_RETRIES_PER_TASK VDGGG_MAX_JOB_MINUTES VDGGG_WORKER_TIMEOUT_SEC \
        VDGGG_AUTO_START_LMS VDGGG_USE_KEEPALIVE_RELAY VDGGG_RELAY_PORT \
        VDGGG_LMS_UPSTREAM VDGGG_NOTIFY VDGGG_TASK_SIZE VDGGG_ALLOW_EXTERNAL \
        VDGGG_MCP_REPOS
}
