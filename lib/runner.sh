#!/usr/bin/env bash
# VDGGG Outer-Driven Runner: drives VDGG state machine & short-lived harness workers.

vdggg_adapter_script() {
    local name="$1"
    printf '%s/adapters/%s.sh\n' "$VDGGG_ROOT" "$name"
}

vdggg_render_prompt() {
    local template="$1" out="$2"
    shift 2
    cp "$template" "$out"
    while [ "$#" -ge 2 ]; do
        local key="$1" val="$2"
        shift 2
        python3 - "$out" "$key" "$val" <<'PY'
import sys
path, key, val = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as f:
    text = f.read()
text = text.replace("{{" + key + "}}", val)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
PY
    done
}

vdggg_invoke_adapter() {
    local wt="$1" stage="$2" prompt_file="$3" output_file="$4"
    local adapter_bin
    adapter_bin=$(vdggg_adapter_script "$VDGGG_ADAPTER")
    if [ ! -x "$adapter_bin" ]; then
        echo "[vdggg-runner] adapter not executable: $adapter_bin" >&2
        return 127
    fi

    VDGG_HOOK_BYPASS=1 \
    VDGGG_WORKTREE="$wt" \
    VDGGG_STAGE="$stage" \
    VDGGG_PROMPT_FILE="$prompt_file" \
    VDGGG_OUTPUT_FILE="$output_file" \
    VDGGG_TIMEOUT_SEC="$VDGGG_WORKER_TIMEOUT_SEC" \
    VDGGG_MODEL="$VDGGG_MODEL" \
    VDGGG_API_BASE="$VDGGG_API_BASE" \
        "$adapter_bin"
}

vdggg_extract_tasks() {
    local todo_file="$1"
    if [ -f "$todo_file" ]; then
        grep -E '^## T[0-9]+' "$todo_file" || true
    fi
}

# End a job that needs its owner, with a reason and a report that status and report can show.
vdggg_job_needs_human() {
    local job_id="$1" wt="$2" reason="$3" tasks_dir="$4"
    vdggg_event_log "$job_id" "ERROR" "$(vdggg_job_get "$job_id" stage)" "$reason"
    vdggg_job_set "$job_id" status "NEEDS_HUMAN"
    vdggg_job_set "$job_id" reason "$reason"
    echo "[vdggg] REPORT: $(vdggg_report_write "$job_id" "$wt" "NEEDS_HUMAN" "$reason" "$tasks_dir")"
    vdggg_notify "VDGGG Needs Human" "$reason"
}

vdggg_run_job() {
    local job_id="$1"
    local kind number repo branch wt started_epoch
    kind=$(vdggg_job_get "$job_id" kind)
    number=$(vdggg_job_get "$job_id" number)
    repo=$(vdggg_job_get "$job_id" repo)
    branch=$(vdggg_job_get "$job_id" branch)
    wt=$(vdggg_job_get "$job_id" worktree)
    started_epoch=$(vdggg_job_get "$job_id" started_epoch)

    local vdgg_loop="$VDGG_REPO/lmstudio/skills/vibesdegogolmstudio/scripts/vdgg-loop.sh"
    local vdgg_state_sh="$VDGG_REPO/.agents/skills/vibesdegogo/scripts/vdgg-state.sh"
    if [ ! -f "$vdgg_loop" ] || [ ! -f "$vdgg_state_sh" ]; then
        vdggg_event_log "$job_id" "ERROR" "init" "VDGG_REPO missing vdgg-loop.sh or vdgg-state.sh" "$VDGG_REPO"
        vdggg_job_set "$job_id" status "FAILED"
        vdggg_job_set "$job_id" reason "VDGG_REPO missing vdgg-loop.sh or vdgg-state.sh: $VDGG_REPO"
        vdggg_report_write "$job_id" "" "FAILED" "VDGG_REPO missing core scripts" "" >/dev/null
        return 1
    fi

    vdggg_job_set "$job_id" status "RUNNING"
    vdggg_job_set_num "$job_id" pid "$$"
    vdggg_job_set "$job_id" stage "runtime"
    vdggg_event_log "$job_id" "INFO" "init" "Job started ($kind #$number)" "adapter=$VDGGG_ADAPTER branch=$branch"

    echo "[vdggg] job=$job_id kind=$kind #$number repo=$repo branch=$branch adapter=$VDGGG_ADAPTER"

    # 1. Ensure local LLM runtime & relay
    vdggg_runtime_ensure
    vdggg_event_log "$job_id" "INFO" "runtime" "Runtime check completed" "api_base=${VDGGG_API_BASE:-default}"

    # 2. Ensure worktree + physical guards
    vdggg_job_set "$job_id" stage "worktree"
    local wt_err
    wt_err="$(vdggg_job_dir "$job_id")/worktree.err"
    if ! { { [ "$kind" != "pr" ] || [ -e "$wt" ] || vdggg_worktree_sync_pr_branch "$repo" "$branch"; } && \
        vdggg_worktree_create "$repo" "$branch" "$wt"; } >/dev/null 2>"$wt_err"; then
        vdggg_job_needs_human "$job_id" "" "Could not prepare the worktree for $branch: $(tail -n 3 "$wt_err" | tr '\n' ' ')" ""
        return 1
    fi
    vdggg_guard_install_hooks "$repo" "$wt"
    [ -n "$(vdggg_job_get "$job_id" base_sha)" ] || \
        vdggg_job_set "$job_id" base_sha "$(git -C "$wt" rev-parse HEAD)"
    vdggg_event_log "$job_id" "INFO" "worktree" "Isolated worktree and physical pre-push guards ready" "$wt"

    # 3. Initialize or resume VDGG session inside worktree
    export VDGG_CODEX_SKILL_DIR="$VDGG_REPO/.agents/skills/vibesdegogo"
    export VDGG_CWD="$wt"
    export VDGG_LM_ROOT="$wt"

    local vdgg_id tasks_dir
    if [ ! -f "$wt/.codex/.vdgg-active" ]; then
        (
            cd "$wt"
            # shellcheck source=/dev/null
            . "$vdgg_state_sh"
            vdgg_state_init >/dev/null
        )
    fi
    vdgg_id=$(cat "$wt/.codex/.vdgg-active")
    tasks_dir="$wt/tasks/vdgg/$vdgg_id"
    mkdir -p "$tasks_dir"
    [ -f "$tasks_dir/assumptions.md" ] || printf '# Assumptions\n\n' > "$tasks_dir/assumptions.md"
    [ -f "$tasks_dir/dead-ends.md" ] || printf '# Dead Ends\n\n' > "$tasks_dir/dead-ends.md"

    # 4. Intake (generate & freeze requirements.md)
    vdggg_job_set "$job_id" stage "intake"
    local test_cmd=""
    if [ ! -f "$tasks_dir/requirements.md" ]; then
        if [ "$kind" = "issue" ]; then
            test_cmd=$(vdggg_intake_gh_issue "$repo" "$number" "$tasks_dir/requirements.md" "$wt") || {
                vdggg_event_log "$job_id" "ERROR" "intake" "Failed to intake issue #$number" "check gh auth or author trust boundary"
                vdggg_job_set "$job_id" status "NEEDS_HUMAN"
                vdggg_job_set "$job_id" reason "intake failed for issue #$number"
                local rpt
                rpt=$(vdggg_report_write "$job_id" "$wt" "NEEDS_HUMAN" "intake failed for issue #$number" "$tasks_dir")
                echo "[vdggg] REPORT: $rpt"
                vdggg_notify "VDGGG Blocked" "Issue #$number intake failed"
                return 1
            }
        else
            test_cmd=$(vdggg_intake_gh_pr "$repo" "$number" "$tasks_dir/requirements.md" "$wt") || {
                vdggg_event_log "$job_id" "ERROR" "intake" "Failed to intake PR #$number" "check gh auth or author trust boundary"
                vdggg_job_set "$job_id" status "NEEDS_HUMAN"
                vdggg_job_set "$job_id" reason "intake failed for pr #$number"
                local rpt
                rpt=$(vdggg_report_write "$job_id" "$wt" "NEEDS_HUMAN" "intake failed for pr #$number" "$tasks_dir")
                echo "[vdggg] REPORT: $rpt"
                vdggg_notify "VDGGG Blocked" "PR #$number intake failed"
                return 1
            }
        fi
    else
        test_cmd=$(vdggg_detect_test_cmd "$wt")
    fi
    vdggg_event_log "$job_id" "INFO" "intake" "Requirements prepared" "test_cmd=$test_cmd"

    # Advance Step 1 (declare) -> Step 2 (requirements) -> Step 3 (investigating, freezes requirements.md)
    if [ ! -f "$wt/.codex/.vdgg-requirements-$vdgg_id.sha256" ]; then
        (cd "$wt" && bash "$vdgg_loop" advance 2 requirements) >/dev/null 2>&1 || true
        (cd "$wt" && bash "$vdgg_loop" advance 3 investigating) >/dev/null
        vdggg_event_log "$job_id" "INFO" "intake" "Froze requirements.md via vdgg-loop.sh"
    fi

    local job_tmp
    job_tmp="$(vdggg_job_dir "$job_id")/work"
    mkdir -p "$job_tmp"

    # A plan supplied with --plan replaces the investigate and plan workers.
    local supplied_plan
    supplied_plan="$(vdggg_job_dir "$job_id")/plan.md"
    if [ -s "$supplied_plan" ] && [ ! -s "$tasks_dir/todo.md" ]; then
        printf '# Investigation\n- Plan supplied by the caller; see todo.md.\n' > "$tasks_dir/investigation.md"
        cp "$supplied_plan" "$tasks_dir/todo.md"
        { (cd "$wt" && bash "$vdgg_loop" advance 4 planning) && \
            (cd "$wt" && bash "$vdgg_loop" advance 5 task-selected); } >/dev/null 2>&1 || \
            vdggg_event_log "$job_id" "WARN" "plan" "vdgg-loop returned non-zero for the supplied plan; continued"
        vdggg_event_log "$job_id" "INFO" "plan" "Plan supplied by the caller; skipped investigate and plan workers"
    fi

    # 5. Step 3: Investigate (short-lived worker)
    if [ ! -s "$tasks_dir/investigation.md" ]; then
        vdggg_job_set "$job_id" stage "investigate"
        vdggg_render_prompt "$VDGGG_ROOT/prompts/investigate.md" "$job_tmp/investigate.prompt.md" \
            "REQUIREMENTS_FILE" "$tasks_dir/requirements.md" \
            "INVESTIGATION_FILE" "$tasks_dir/investigation.md" \
            "ASSUMPTIONS_FILE" "$tasks_dir/assumptions.md"
        local inv_rc=0
        vdggg_invoke_adapter "$wt" "investigate" "$job_tmp/investigate.prompt.md" "$job_tmp/investigate.out" || inv_rc=$?
        if [ "$inv_rc" -ne 0 ]; then
            vdggg_event_log "$job_id" "WARN" "investigate" "Investigate worker exited non-zero; continued without stopping" "rc=$inv_rc"
        fi
        if [ ! -s "$tasks_dir/investigation.md" ] && [ -s "$job_tmp/investigate.out" ]; then
            cp "$job_tmp/investigate.out" "$tasks_dir/investigation.md"
            vdggg_event_log "$job_id" "FALLBACK" "investigate" "Worker did not write investigation.md; copied stdout instead"
        fi
        if [ ! -s "$tasks_dir/investigation.md" ]; then
            printf '# Investigation\n- Auto-proceeded.\n' > "$tasks_dir/investigation.md"
            vdggg_event_log "$job_id" "FALLBACK" "investigate" "Empty investigation output; created minimal placeholder and continued"
        else
            vdggg_event_log "$job_id" "INFO" "investigate" "Investigation completed"
        fi
        (cd "$wt" && bash "$vdgg_loop" advance 4 planning) >/dev/null 2>&1 || \
            vdggg_event_log "$job_id" "WARN" "investigate" "vdgg-loop advance 4 planning returned non-zero; continued"
    fi

    # 6. Step 4: Plan (short-lived worker)
    if [ ! -s "$tasks_dir/todo.md" ]; then
        vdggg_job_set "$job_id" stage "plan"
        vdggg_render_prompt "$VDGGG_ROOT/prompts/plan.md" "$job_tmp/plan.prompt.md" \
            "REQUIREMENTS_FILE" "$tasks_dir/requirements.md" \
            "INVESTIGATION_FILE" "$tasks_dir/investigation.md" \
            "TODO_FILE" "$tasks_dir/todo.md" \
            "TASK_SIZE" "$VDGGG_TASK_SIZE" \
            "ASSUMPTIONS_FILE" "$tasks_dir/assumptions.md"
        local plan_rc=0
        vdggg_invoke_adapter "$wt" "plan" "$job_tmp/plan.prompt.md" "$job_tmp/plan.out" || plan_rc=$?
        if [ "$plan_rc" -ne 0 ]; then
            vdggg_event_log "$job_id" "WARN" "plan" "Plan worker exited non-zero; continued without stopping" "rc=$plan_rc"
        fi
        if [ ! -s "$tasks_dir/todo.md" ] && [ -s "$job_tmp/plan.out" ]; then
            cp "$job_tmp/plan.out" "$tasks_dir/todo.md"
            vdggg_event_log "$job_id" "FALLBACK" "plan" "Worker did not write todo.md; copied stdout instead"
        fi
        if ! grep -qE '^## T[0-9]+' "$tasks_dir/todo.md" 2>/dev/null; then
            printf '# Todo\n\n## T1: Implement fix for %s #%s\n- Resolve requirements and pass tests.\n' "$kind" "$number" > "$tasks_dir/todo.md"
            vdggg_event_log "$job_id" "FALLBACK" "plan" "No ## T<n> tasks found in todo.md; synthesized default T1 task and continued"
        else
            vdggg_event_log "$job_id" "INFO" "plan" "Task plan ready"
        fi
        (cd "$wt" && bash "$vdgg_loop" advance 5 task-selected) >/dev/null 2>&1 || \
            vdggg_event_log "$job_id" "WARN" "plan" "vdgg-loop advance 5 task-selected returned non-zero; continued"
    fi

    # 7. Step 5-6: Task-by-task implementation + deterministic test + retry loop
    vdggg_job_set "$job_id" stage "implement"
    local total_retries=0
    local task_idx=0
    local task_line
    while IFS= read -r task_line; do
        [ -n "$task_line" ] || continue
        task_idx=$((task_idx + 1))
        local attempt=1
        local task_passed=0
        local last_err=""

        while [ "$attempt" -le "$VDGGG_MAX_RETRIES_PER_TASK" ]; do
            if ! vdggg_guard_check_time_budget "$started_epoch" "$VDGGG_MAX_JOB_MINUTES"; then
                vdggg_event_log "$job_id" "ERROR" "implement" "Time budget exceeded (${VDGGG_MAX_JOB_MINUTES}m); stopping safely" "$task_line"
                local pr_url
                pr_url=$(vdggg_deliver_finish "$wt" "$job_id" "$kind" "$number" "$branch" "NEEDS_HUMAN" "Time budget exceeded (${VDGGG_MAX_JOB_MINUTES}m)" "$tasks_dir") || true
                vdggg_job_set "$job_id" status "NEEDS_HUMAN"
                vdggg_job_set "$job_id" reason "Time budget exceeded"
                vdggg_job_set "$job_id" pr_url "$pr_url"
                echo "[vdggg] REPORT: $(vdggg_report_file "$job_id")"
                vdggg_notify "VDGGG Needs Human" "$kind #$number hit time budget"
                return 1
            fi

            echo "[vdggg] task=$task_idx ($task_line) attempt=$attempt/$VDGGG_MAX_RETRIES_PER_TASK"
            vdggg_render_prompt "$VDGGG_ROOT/prompts/implement.md" "$job_tmp/impl-${task_idx}-${attempt}.prompt.md" \
                "TASK_TITLE" "$task_line" \
                "REQUIREMENTS_FILE" "$tasks_dir/requirements.md" \
                "TODO_FILE" "$tasks_dir/todo.md" \
                "ASSUMPTIONS_FILE" "$tasks_dir/assumptions.md" \
                "DEAD_ENDS_FILE" "$tasks_dir/dead-ends.md" \
                "TEST_CMD" "$test_cmd" \
                "LAST_ERROR" "${last_err:-(first attempt)}"

            local rc=0
            vdggg_invoke_adapter "$wt" "implement" "$job_tmp/impl-${task_idx}-${attempt}.prompt.md" "$job_tmp/impl-${task_idx}-${attempt}.out" </dev/null || rc=$?
            if [ "$rc" -eq 124 ]; then
                vdggg_event_log "$job_id" "WARN" "implement" "Worker timed out on $task_line (attempt $attempt)" "timeout=${VDGGG_WORKER_TIMEOUT_SEC}s"
            elif [ "$rc" -ne 0 ]; then
                vdggg_event_log "$job_id" "WARN" "implement" "Worker exited non-zero on $task_line (attempt $attempt)" "rc=$rc"
            fi

            # Deterministic test verification owned by outer runner
            local test_out="$job_tmp/test-${task_idx}-${attempt}.out"
            if (cd "$wt" && sh -c "$test_cmd") > "$test_out" 2>&1 </dev/null; then
                task_passed=1
                vdggg_deliver_commit_if_dirty "$wt" "feat(vdggg): complete $task_line"
                if [ "$attempt" -gt 1 ]; then
                    vdggg_event_log "$job_id" "INFO" "implement" "Task passed after self-heal retry ($attempt attempts)" "$task_line"
                else
                    vdggg_event_log "$job_id" "INFO" "implement" "Task passed on first attempt" "$task_line"
                fi
                break
            else
                last_err=$(tail -n 40 "$test_out")
                local err_one_line
                err_one_line=$(printf '%s\n' "$last_err" | tail -n 1 | cut -c1-160)
                printf '\n### Task %s attempt %s (adapter_rc=%s)\n```\n%s\n```\n' \
                    "$task_idx" "$attempt" "$rc" "$last_err" >> "$tasks_dir/dead-ends.md"
                total_retries=$((total_retries + 1))
                vdggg_job_set_num "$job_id" retries "$total_retries"
                vdggg_event_log "$job_id" "RETRY" "implement" "Test failed on $task_line (attempt $attempt/$VDGGG_MAX_RETRIES_PER_TASK)" "$err_one_line"
            fi
            attempt=$((attempt + 1))
        done

        if [ "$task_passed" -ne 1 ]; then
            vdggg_event_log "$job_id" "ERROR" "implement" "Retry limit reached (${VDGGG_MAX_RETRIES_PER_TASK}); handing off to human" "$task_line"
            local pr_url
            pr_url=$(vdggg_deliver_finish "$wt" "$job_id" "$kind" "$number" "$branch" "NEEDS_HUMAN" "Task failed after ${VDGGG_MAX_RETRIES_PER_TASK} retries: $task_line" "$tasks_dir") || true
            vdggg_job_set "$job_id" status "NEEDS_HUMAN"
            vdggg_job_set "$job_id" reason "Retry limit reached on $task_line"
            vdggg_job_set "$job_id" pr_url "$pr_url"
            echo "[vdggg] REPORT: $(vdggg_report_file "$job_id")"
            vdggg_notify "VDGGG Needs Human" "$kind #$number hit retry limit"
            return 1
        fi
    done < <(vdggg_extract_tasks "$tasks_dir/todo.md")

    # 8. Step 7: Independent acceptance verification via vdgg-loop.sh
    vdggg_job_set "$job_id" stage "acceptance"
    if ! (cd "$wt" && bash "$vdgg_loop" acceptance) > "$job_tmp/acceptance.out" 2>&1; then
        local acc_err
        acc_err=$(tail -n 40 "$job_tmp/acceptance.out")
        printf '\n### Acceptance failure\n```\n%s\n```\n' "$acc_err" >> "$tasks_dir/dead-ends.md"
        vdggg_event_log "$job_id" "ERROR" "acceptance" "VDGG acceptance criteria failed" "$(printf '%s\n' "$acc_err" | tail -n 1 | cut -c1-160)"
        local pr_url
        pr_url=$(vdggg_deliver_finish "$wt" "$job_id" "$kind" "$number" "$branch" "NEEDS_HUMAN" "VDGG acceptance criteria failed" "$tasks_dir") || true
        vdggg_job_set "$job_id" status "NEEDS_HUMAN"
        vdggg_job_set "$job_id" reason "Acceptance gate failed"
        vdggg_job_set "$job_id" pr_url "$pr_url"
        echo "[vdggg] REPORT: $(vdggg_report_file "$job_id")"
        vdggg_notify "VDGGG Needs Human" "$kind #$number failed acceptance"
        return 1
    fi
    vdggg_event_log "$job_id" "INFO" "acceptance" "VDGG acceptance criteria passed"

    # 9. Deliver & notify
    vdggg_job_set "$job_id" stage "deliver"
    local pr_url
    pr_url=$(vdggg_deliver_finish "$wt" "$job_id" "$kind" "$number" "$branch" "DONE" "All tasks and VDGG acceptance criteria passed" "$tasks_dir") || {
        vdggg_job_needs_human "$job_id" "$wt" "Tests passed, but the push of $branch failed; the commits are only on this machine" "$tasks_dir"
        return 1
    }
    vdggg_job_set "$job_id" status "DONE"
    vdggg_job_set "$job_id" stage "done"
    vdggg_job_set "$job_id" pr_url "$pr_url"
    vdggg_job_set "$job_id" reason "Completed"

    local final_report
    final_report=$(vdggg_report_file "$job_id")
    vdggg_notify "VDGGG Done" "$kind #$number completed (${pr_url:-branch $branch})"
    echo "[vdggg] DONE job=$job_id branch=$branch pr=${pr_url:-(local)} report=$final_report"
    return 0
}
