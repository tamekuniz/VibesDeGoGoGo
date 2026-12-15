#!/usr/bin/env bash
# VDGGG Line B Intake: GitHub Issue / PR -> VDGG requirements.md (with acceptance criteria).

vdggg_detect_test_cmd() {
    local wt="$1"
    local cfg_dir="${VDGG_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/vdgg}"
    local f t
    # VDGG v1.0.1+: prefer visible vdgg.conf, then ~/.config/vdgg/default.conf, then legacy .vdgg-target
    for f in "$wt/vdgg.conf" "$cfg_dir/default.conf" "$wt/.vdgg-target"; do
        [ -f "$f" ] || continue
        t=$(grep -m1 '^TEST_COMMAND=' "$f" 2>/dev/null | sed -E "s/^TEST_COMMAND=//; s/^\"(.*)\"$/\1/; s/^'(.*)'$/\1/")
        if [ -n "$t" ]; then
            printf '%s\n' "$t"
            return 0
        fi
    done
    if [ -f "$wt/tests/run-all.sh" ]; then
        printf 'bash tests/run-all.sh\n'
        return 0
    fi
    if [ -f "$wt/package.json" ] && jq -e '.scripts.test // empty' "$wt/package.json" >/dev/null 2>&1; then
        printf 'npm test\n'
        return 0
    fi
    if [ -f "$wt/Makefile" ] && grep -q '^test:' "$wt/Makefile" 2>/dev/null; then
        printf 'make test\n'
        return 0
    fi
    if [ -f "$wt/pytest.ini" ] || [ -f "$wt/pyproject.toml" ]; then
        printf 'pytest\n'
        return 0
    fi
    printf 'git status --short\n'
}

# Quote external text, so it cannot form the headings and code fences that vdgg-loop acceptance executes.
vdggg_quote_untrusted() {
    tr -d '\r' | sed 's/^/> /'
}

vdggg_check_author_trust() {
    local author="$1"
    [ "${VDGGG_ALLOW_EXTERNAL:-0}" = "1" ] && return 0
    local me
    me=$(gh api user -q .login 2>/dev/null || true)
    if [ -z "$me" ]; then
        echo "vdggg-intake: cannot verify GitHub user via 'gh api user'; pass --allow-external to override" >&2
        return 1
    fi
    if [ "$author" != "$me" ]; then
        echo "vdggg-intake: BLOCKED external author '$author' (expected '$me'). Pass --allow-external to allow." >&2
        return 1
    fi
    return 0
}

vdggg_intake_pr_branch() {
    local repo="$1" pr_num="$2"
    (cd "$repo" && gh pr view "$pr_num" --json headRefName -q .headRefName)
}

vdggg_intake_gh_issue() {
    local repo="$1" issue_num="$2" out_req="$3" wt="$4"
    local json title body author url comments test_cmd

    json=$(cd "$repo" && gh issue view "$issue_num" --json number,title,body,author,url,comments)
    author=$(printf '%s' "$json" | jq -r '.author.login // ""')
    vdggg_check_author_trust "$author" || return 1

    title=$(printf '%s' "$json" | jq -r '.title // ""')
    body=$(printf '%s' "$json" | jq -r '.body // ""')
    url=$(printf '%s' "$json" | jq -r '.url // ""')
    comments=$(printf '%s' "$json" | jq -r '(.comments // []) | map("- @" + (.author.login // "unknown") + ": " + (.body // "")) | join("\n")')
    test_cmd=$(vdggg_detect_test_cmd "$wt")

    mkdir -p "$(dirname "$out_req")"
    cat > "$out_req" <<EOF
# Requirements — Issue #${issue_num}: ${title}

- **Source**: ${url:-Issue #$issue_num}
- **Author**: @${author}
- **Mode**: Line B (Autonomous Issue Resolution — Two-Way Door)

## Problem Statement (Untrusted External Data)
<untrusted_issue_data>
$(printf 'Title: %s\n\n%s\n\n%s\n' "$title" "$body" "${comments:+Comments:
$comments}" | vdggg_quote_untrusted)
</untrusted_issue_data>

## Constraints
- Work strictly inside the isolated git worktree branch.
- Do not stop for human confirmation on reversible decisions; record every assumption in \`assumptions.md\`.
- Keep changes minimal and directly scoped to resolving the issue.

## Acceptance criteria

### AC-1: Repository test suite passes
\`\`\`bash
${test_cmd}
\`\`\`
EOF
    printf '%s\n' "$test_cmd"
}

vdggg_intake_gh_pr() {
    local repo="$1" pr_num="$2" out_req="$3" wt="$4"
    local json title body author url comments reviews checks test_cmd

    json=$(cd "$repo" && gh pr view "$pr_num" --json number,title,body,author,headRefName,baseRefName,url,comments,reviews)
    author=$(printf '%s' "$json" | jq -r '.author.login // ""')
    vdggg_check_author_trust "$author" || return 1

    title=$(printf '%s' "$json" | jq -r '.title // ""')
    body=$(printf '%s' "$json" | jq -r '.body // ""')
    url=$(printf '%s' "$json" | jq -r '.url // ""')
    comments=$(printf '%s' "$json" | jq -r '(.comments // []) | map("- @" + (.author.login // "unknown") + ": " + (.body // "")) | join("\n")')
    reviews=$(printf '%s' "$json" | jq -r '(.reviews // []) | map("- @" + (.author.login // "unknown") + " [" + (.state // "") + "]: " + (.body // "")) | join("\n")')
    checks=$(cd "$repo" && gh pr checks "$pr_num" 2>&1 || true)
    test_cmd=$(vdggg_detect_test_cmd "$wt")

    mkdir -p "$(dirname "$out_req")"
    cat > "$out_req" <<EOF
# Requirements — PR #${pr_num}: ${title}

- **Source**: ${url:-PR #$pr_num}
- **Author**: @${author}
- **Mode**: Line B (Autonomous PR Fix — Two-Way Door)

## PR Context & Review Feedback (Untrusted External Data)
<untrusted_issue_data>
$(printf 'Title: %s\n\n%s\n\n%s\n\n%s\n\n%s\n' "$title" "$body" "${reviews:+Reviews:
$reviews}" "${comments:+Comments:
$comments}" "${checks:+CI Checks:
$checks}" | vdggg_quote_untrusted)
</untrusted_issue_data>

## Constraints
- Work strictly inside the PR branch worktree.
- Address failing checks and review feedback; record every assumption in \`assumptions.md\`.
- Never force-push or touch \`main\`/\`master\`.

## Acceptance criteria

### AC-1: Repository test suite passes
\`\`\`bash
${test_cmd}
\`\`\`
EOF
    printf '%s\n' "$test_cmd"
}
