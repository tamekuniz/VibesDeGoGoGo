#!/usr/bin/env bash
# VDGGG macOS desktop notification helper.

vdggg_notify() {
    local title="$1" message="$2"
    [ "${VDGGG_NOTIFY:-1}" = "1" ] || return 0
    [ "$(uname -s)" = "Darwin" ] || return 0
    command -v osascript >/dev/null 2>&1 || return 0

    local safe_title safe_msg
    safe_title=$(printf '%s' "$title" | tr -d '"' | tr '\n' ' ')
    safe_msg=$(printf '%s' "$message" | tr -d '"' | tr '\n' ' ')
    osascript -e "display notification \"$safe_msg\" with title \"$safe_title\"" >/dev/null 2>&1 || true
}
