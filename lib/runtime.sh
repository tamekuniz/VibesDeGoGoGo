#!/usr/bin/env bash
# VDGGG local LLM runtime manager (LM Studio auto-start + VDGG keepalive-relay).

vdggg_runtime_port_open() {
    local port="$1"
    (echo >/dev/tcp/127.0.0.1/"$port") >/dev/null 2>&1
}

vdggg_runtime_ensure_lms() {
    [ "${VDGGG_AUTO_START_LMS:-1}" = "1" ] || return 0
    command -v lms >/dev/null 2>&1 || return 0

    local status_out
    status_out=$(lms status 2>&1 || true)
    if printf '%s\n' "$status_out" | grep -qiE 'Server:[[:space:]]*OFF|not running'; then
        echo "[vdggg-runtime] LM Studio server is OFF — starting via lms server start" >&2
        lms server start >/dev/null 2>&1 || {
            echo "[vdggg-runtime] warning: lms server start failed" >&2
            return 1
        }
    fi
    return 0
}

vdggg_runtime_ensure_relay() {
    [ "${VDGGG_USE_KEEPALIVE_RELAY:-1}" = "1" ] || return 0
    local relay_js="$VDGG_REPO/relay/keepalive-relay.mjs"
    [ -f "$relay_js" ] || return 0
    command -v node >/dev/null 2>&1 || return 0

    local port="${VDGGG_RELAY_PORT:-8077}"
    local upstream="${VDGGG_LMS_UPSTREAM:-http://127.0.0.1:1234}"
    local relay_log="$VDGGG_STATE_DIR/relay.log"
    mkdir -p "$VDGGG_STATE_DIR"

    if ! vdggg_runtime_port_open "$port"; then
        echo "[vdggg-runtime] starting keepalive-relay on :$port -> $upstream" >&2
        nohup env UPSTREAM="$upstream" PORT="$port" KEEPALIVE_MS=5000 \
            node "$relay_js" >> "$relay_log" 2>&1 </dev/null &
        local i=0
        while [ "$i" -lt 20 ]; do
            if vdggg_runtime_port_open "$port"; then
                break
            fi
            sleep 0.2
            i=$((i + 1))
        done
    fi

    if [ -z "${VDGGG_API_BASE:-}" ]; then
        export VDGGG_API_BASE="http://127.0.0.1:${port}/v1"
    fi
    return 0
}

vdggg_runtime_ensure() {
    # Skip runtime startup for mock adapter in offline tests.
    if [ "${VDGGG_ADAPTER:-}" = "mock" ]; then
        return 0
    fi
    vdggg_runtime_ensure_lms || true
    vdggg_runtime_ensure_relay || true
}
