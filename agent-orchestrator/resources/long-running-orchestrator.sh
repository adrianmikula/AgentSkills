#!/bin/bash
# Long-running orchestrator that polls for new GitHub issues and PR health issues
# Usage: ./long-running-orchestrator.sh <owner> <repo> [issue-interval-seconds] [pr-interval-seconds]
# Default intervals: 300 seconds (5 minutes) for both
#
# Event-driven wake-up (opt-in): set ORCHESTRATOR_WAKEUP=1 to invoke a
# one-shot `devin -p` orchestrator cycle (flock-serialized) whenever a delta
# is detected. Default (unset or 0): detection only, printed to stdout.
# Optional env vars:
#   ORCHESTRATOR_WAKEUP=0|1        enable/disable wake-up cycles (default 0)
#   ORCHESTRATOR_WAKEUP_LOCK=path  lock file (default /tmp/orchestrator-<owner>-<repo>.lock)
#   ORCHESTRATOR_DEVIN_BIN=name    devin CLI binary (default "devin")
#   ORCHESTRATOR_WAKEUP_TIMEOUT=s  max seconds per cycle before it is killed
#                                  (default 1800; 0 disables the timeout)

set -e

OWNER=$1
REPO=$2
INTERVAL=${3:-300}
PR_INTERVAL=${4:-300}

if [ -z "$OWNER" ] || [ -z "$REPO" ]; then
    echo "Usage: $0 <owner> <repo> [issue-interval-seconds] [pr-interval-seconds]"
    echo "Example: $0 adrianmikula AgentSkills 300 300"
    exit 1
fi

# Locate helper scripts relative to this script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Check if gh CLI is installed
if ! command -v gh &> /dev/null; then
    echo "Error: GitHub CLI (gh) is not installed. Please install it first."
    exit 1
fi

# Check if authenticated
gh auth status &> /dev/null || {
    echo "Error: Not authenticated with GitHub CLI. Run 'gh auth login' first."
    exit 1
}

# State file for tracking processed issues
STATE_FILE=".orchestrator-state.json"
PROCESSED_FILE=".processed-issues.txt"
PR_HEALTH_FILE=".pr-health.json"
# Snapshot of the last-seen issue set, used for delta detection
# (new / changed / closed) instead of an ever-growing processed list.
SNAPSHOT_FILE=".issue-snapshot.json"
UNREVIEWED_FILE=".unreviewed-prs.json"
# Edge-trigger baselines for the level-triggered detectors: canonical
# fingerprints of the last acknowledged PR-health / unreviewed-PR item sets.
# A wake fires only when the set changes, so a persistent condition (failing
# check awaiting a human, unreviewed draft PR) does not re-fire a paid cycle
# every PR_INTERVAL.
PR_HEALTH_SEEN_FILE=".pr-health-seen.json"
UNREVIEWED_SEEN_FILE=".unreviewed-prs-seen.json"
LAST_PR_POLL=0
BASELINED=0

# Initialize state file if it doesn't exist
if [ ! -f "$STATE_FILE" ]; then
    echo '{"active_subagents": [], "last_poll": null, "processed_issues": [], "pr_maintenance_agent": null}' > "$STATE_FILE"
fi

# Initialize processed issues file if it doesn't exist
if [ ! -f "$PROCESSED_FILE" ]; then
    touch "$PROCESSED_FILE"
fi

# ---------------------------------------------------------------------------
# Event-driven wake-up (opt-in via ORCHESTRATOR_WAKEUP=1)
#
# The poller stays dumb: it only detects deltas (issue changes, PR-health
# items, unreviewed PRs). When wake-up is enabled, any delta invokes a
# one-shot `devin -p` orchestrator cycle — a fresh stateless session that
# reads the state file + event log (its memory), reconciles against live
# GitHub, acts, and exits. Idle time costs $0.
# ---------------------------------------------------------------------------
WAKEUP_ENABLED=${ORCHESTRATOR_WAKEUP:-0}
WAKEUP_LOCK_FILE=${ORCHESTRATOR_WAKEUP_LOCK:-"/tmp/orchestrator-${OWNER}-${REPO}.lock"}
CYCLE_PROMPT_TEMPLATE="$SCRIPT_DIR/cycle-prompt.txt"
DEVIN_BIN=${ORCHESTRATOR_DEVIN_BIN:-devin}
WAKEUP_LOCK_FD=""
WAKEUP_TIMEOUT=${ORCHESTRATOR_WAKEUP_TIMEOUT:-1800}
# Non-numeric timeout values fall back to the default; 0 disables the timeout.
case "$WAKEUP_TIMEOUT" in ''|*[!0-9]*) WAKEUP_TIMEOUT=1800 ;; esac
# Set to 1 by run_wakeup_cycle once a cycle is actually launched; the poll
# loop uses it to decide whether detection baselines may advance.
WAKE_CYCLE_INVOKED=0

# Update a timestamp field in the state file; best-effort, never fails.
update_state_timestamp() {
    local field="$1"
    if jq --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ".$field = \$time" \
        "$STATE_FILE" > "$STATE_FILE.tmp" 2>/dev/null; then
        mv "$STATE_FILE.tmp" "$STATE_FILE" 2>/dev/null || rm -f "$STATE_FILE.tmp"
    else
        rm -f "$STATE_FILE.tmp"
    fi
    return 0
}

# Invoke a one-shot orchestrator cycle for the given wake reason.
# Serialized via flock so overlapping cycles cannot double-spawn subagents;
# deltas accumulate in the snapshot/health files, so a queued or running
# cycle sees full current state rather than just the waking event.
# Always returns 0 — a failed cycle must never kill the poller.
run_wakeup_cycle() {
    local reason="$1"
    [ "$WAKEUP_ENABLED" = "1" ] || return 0

    command -v flock &> /dev/null || { echo "[wakeup] WARNING: flock not found; cycle skipped"; return 0; }
    command -v timeout &> /dev/null || { echo "[wakeup] WARNING: timeout not found (coreutils); cycle skipped"; return 0; }
    command -v "$DEVIN_BIN" &> /dev/null || { echo "[wakeup] WARNING: '$DEVIN_BIN' not found (set ORCHESTRATOR_DEVIN_BIN); cycle skipped"; return 0; }
    [ -f "$CYCLE_PROMPT_TEMPLATE" ] || { echo "[wakeup] WARNING: $CYCLE_PROMPT_TEMPLATE not found; cycle skipped"; return 0; }

    # Verify the lock file is writable before opening the fd (a failed exec
    # redirection would kill this script under set -e).
    ( : >> "$WAKEUP_LOCK_FILE" ) 2>/dev/null || { echo "[wakeup] WARNING: cannot write lock file $WAKEUP_LOCK_FILE; cycle skipped"; return 0; }
    if [ -z "$WAKEUP_LOCK_FD" ]; then
        exec {WAKEUP_LOCK_FD}>"$WAKEUP_LOCK_FILE" || return 0
    fi
    if ! flock -n "$WAKEUP_LOCK_FD"; then
        echo "[wakeup] another orchestrator cycle holds $WAKEUP_LOCK_FILE; skipping (deltas accumulate for the next cycle)"
        return 0
    fi

    # Stamp invocation time so a dead `devin` auth or crashed cycle is
    # noticeable: last_wakeup_invoked vs last_successful_cycle.
    update_state_timestamp "last_wakeup_invoked"

    # Build the concrete prompt from the template (substitutes repo identity
    # and working directory; everything else is generic).
    local prompt_file rc=0
    prompt_file=$(mktemp "${TMPDIR:-/tmp}/orchestrator-cycle-XXXXXX.txt") || { flock -u "$WAKEUP_LOCK_FD"; return 0; }
    sed -e "s|{{OWNER}}|$OWNER|g" \
        -e "s|{{REPO}}|$REPO|g" \
        -e "s|{{REPO_ROOT}}|$PWD|g" \
        "$CYCLE_PROMPT_TEMPLATE" > "$prompt_file" || { rm -f "$prompt_file"; flock -u "$WAKEUP_LOCK_FD"; return 0; }

    echo "[wakeup] delta detected ($reason); invoking orchestrator cycle via $DEVIN_BIN -p"
    if [ -x "$SCRIPT_DIR/log-event.sh" ]; then
        local details
        details=$(jq -nc --arg reason "$reason" '{reason: $reason, phase: "started"}' 2>/dev/null || echo '{}')
        "$SCRIPT_DIR/log-event.sh" action "orchestrator wake-up cycle started" "$details" || true
    fi

    # --respect-workspace-trust false is required: -p mode cannot show the
    # workspace-trust prompt. The lock fd is held for the whole cycle and is
    # released below (or automatically if this script dies).
    # The cycle runs under `timeout` so a hung `devin -p` cannot stall the
    # poll loop (and all detection) forever; rc 124/137 flow into the error
    # path below. `timeout 0` means no timeout. WAKE_CYCLE_INVOKED marks that
    # the wake was consumed: detection baselines advance even if the cycle
    # later fails or times out.
    WAKE_CYCLE_INVOKED=1
    timeout --kill-after=30 "$WAKEUP_TIMEOUT" \
        "$DEVIN_BIN" -p --prompt-file "$prompt_file" --respect-workspace-trust false || rc=$?
    rm -f "$prompt_file"
    flock -u "$WAKEUP_LOCK_FD" || true

    echo "[wakeup] cycle finished with exit code $rc"
    if [ -x "$SCRIPT_DIR/log-event.sh" ]; then
        local details
        details=$(jq -nc --arg reason "$reason" --argjson rc "$rc" '{reason: $reason, exit_code: $rc}' 2>/dev/null || echo '{}')
        "$SCRIPT_DIR/log-event.sh" action "orchestrator wake-up cycle finished" "$details" || true
    fi

    if [ "$rc" -eq 0 ]; then
        update_state_timestamp "last_successful_cycle"
    else
        local fail_msg="orchestrator wake-up cycle failed"
        if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
            fail_msg="orchestrator wake-up cycle timed out after ${WAKEUP_TIMEOUT}s"
        fi
        if [ -x "$SCRIPT_DIR/log-event.sh" ]; then
            "$SCRIPT_DIR/log-event.sh" error "$fail_msg" \
                "$(jq -nc --arg reason "$reason" --argjson rc "$rc" '{reason: $reason, exit_code: $rc}' 2>/dev/null || echo '{}')" || true
        fi
    fi
    return 0
}

# Fetch open issues as a JSON array. Returns non-zero on any API/CLI failure
# so callers can skip the cycle instead of treating errors as "no issues".
fetch_open_issues() {
    gh issue list --repo "$OWNER/$REPO" --state open \
        --json number,title,labels,assignees,createdAt,updatedAt --limit 50
}

# Write the issue snapshot atomically:
# {"issues": {"<number>": {"title":..., "updatedAt":...}}}
write_issue_snapshot() {
    jq -c '{issues: ([.[] | {key: (.number|tostring), value: {title: .title, updatedAt: .updatedAt}}] | from_entries)}' \
        > "$SNAPSHOT_FILE.tmp" <<<"$1" && mv "$SNAPSHOT_FILE.tmp" "$SNAPSHOT_FILE"
}

# Diff the live issue array against the snapshot's issue map.
# Emits {"new": [...], "changed": [...], "closed": [...]} entries {number,title}.
compute_issue_deltas() {
    jq -n --argjson old "$1" --argjson new "$2" '
        ($new | map({key: (.number|tostring), value: {number, title, updatedAt}}) | from_entries) as $n
        | {
            new:     [$n | to_entries[] | select($old[.key] == null) | .value | {number, title}],
            changed: [$n | to_entries[] | select($old[.key] != null and $old[.key].updatedAt != .value.updatedAt) | .value | {number, title}],
            closed:  [$old | to_entries[] | select($n[.key] == null) | {number: (.key|tonumber), title: .value.title}]
          }'
}

# Re-baseline on startup: seed the snapshot from live API state so that a
# restart, network outage, or machine sleep cannot silently skip or
# misreport deltas. If the fetch fails, the first successful poll in the
# loop below will establish the baseline instead.
echo "Re-baselining issue snapshot from live API..."
if STARTUP_ISSUES=$(fetch_open_issues 2>/dev/null) && jq -e 'type == "array"' > /dev/null <<<"$STARTUP_ISSUES"; then
    write_issue_snapshot "$STARTUP_ISSUES"
    BASELINED=1
    echo "Baseline established: $(jq 'length' <<<"$STARTUP_ISSUES") open issue(s) tracked in $SNAPSHOT_FILE"
else
    echo "Warning: startup baseline fetch failed; first successful poll will establish the baseline"
fi

echo "=== Long-Running Orchestrator Started ==="
echo "Repository: $OWNER/$REPO"
echo "Poll interval (issues): ${INTERVAL} seconds"
echo "Poll interval (PR health): ${PR_INTERVAL} seconds"
echo "State file: $STATE_FILE"
echo "Processed issues file: $PROCESSED_FILE"
echo "Issue snapshot file: $SNAPSHOT_FILE"
echo "PR health file: $PR_HEALTH_FILE"
echo "Press Ctrl+C to stop"
echo ""

# Trap Ctrl+C to exit gracefully
trap 'echo ""; echo "=== Orchestrator stopped ==="; exit 0' INT

# Main polling loop
while true; do
    echo "[heartbeat] $(date -u '+%Y-%m-%dT%H:%M:%SZ') issue poll cycle"
    WAKE_REASONS=""
    WAKE_CYCLE_INVOKED=0
    # Pending baselines: committed only after the wake decision below, so a
    # skipped wake (flock contention, missing devin) re-detects the same
    # deltas on the next poll instead of losing them.
    SNAPSHOT_PENDING=""
    PR_HEALTH_NORM_PENDING=""
    UNREVIEWED_NORM_PENDING=""

    # Fetch open issues; skip the cycle on failure (never treat errors as "no issues")
    if ISSUES=$(fetch_open_issues 2>/dev/null) && jq -e 'type == "array"' > /dev/null <<<"$ISSUES"; then
        # Read previous snapshot; missing/corrupt snapshot means "needs baseline"
        OLD='{}'
        HAS_SNAPSHOT=0
        if [ "$BASELINED" -eq 1 ] && [ -f "$SNAPSHOT_FILE" ]; then
            PARSED=$(jq -c '.issues // empty' "$SNAPSHOT_FILE" 2>/dev/null || true)
            if [ -n "$PARSED" ] && jq -e 'type == "object"' > /dev/null <<<"$PARSED"; then
                OLD="$PARSED"
                HAS_SNAPSHOT=1
            fi
        fi

        if [ "$HAS_SNAPSHOT" -eq 0 ]; then
            # Establish/re-establish baseline; report no deltas this cycle
            write_issue_snapshot "$ISSUES"
            BASELINED=1
            echo "[heartbeat] baseline established: $(jq 'length' <<<"$ISSUES") open issue(s) tracked in $SNAPSHOT_FILE"
        else
            DELTAS=$(compute_issue_deltas "$OLD" "$ISSUES")
            NEW_N=$(jq '.new | length' <<<"$DELTAS")
            CHG_N=$(jq '.changed | length' <<<"$DELTAS")
            CLS_N=$(jq '.closed | length' <<<"$DELTAS")
            ISSUE_COUNT=$(jq 'length' <<<"$ISSUES")

            echo "[heartbeat] issues: $ISSUE_COUNT open | +$NEW_N new ~$CHG_N changed -$CLS_N closed"

            if [ $((NEW_N + CHG_N + CLS_N)) -gt 0 ]; then
                WAKE_REASONS="issues(+${NEW_N} new, ~${CHG_N} changed, -${CLS_N} closed)"
            fi

            # Report deltas so the orchestrator wakes to act
            jq -r '.new[]     | "New issue detected: #\(.number) - \(.title)"' <<<"$DELTAS"
            jq -r '.changed[] | "Issue updated (re-triage): #\(.number) - \(.title)"' <<<"$DELTAS"
            jq -r '.closed[]  | "Issue closed: #\(.number) - \(.title)"' <<<"$DELTAS"

            # Record newly-seen issue numbers for backward compatibility with
            # consumers of .processed-issues.txt, and skip issues that already
            # have an active subagent.
            jq -r '.new[].number' <<<"$DELTAS" | while read -r issue_num; do
                if jq -e ".active_subagents[] | select(.issue_number == $issue_num)" "$STATE_FILE" > /dev/null 2>&1; then
                    echo "Issue #$issue_num already has an active subagent; skipping spawn"
                    continue
                fi
                grep -qx "$issue_num" "$PROCESSED_FILE" 2>/dev/null \
                    || echo "$issue_num" >> "$PROCESSED_FILE"
                echo "TODO: Create worktree and spawn subagent for issue #$issue_num"
                # This is where the orchestrator would:
                # 1. Create a worktree at .worktrees/issue-$issue_num
                # 2. Create a branch feature/issue-$issue_num-description
                # 3. Launch a subagent with the issue details
                # 4. Add to active_subagents in state file
                # 5. Notify via Slack
            done

            # Defer persisting the new snapshot until after the wake decision:
            # if the wake is skipped (flock contention) the old snapshot stays
            # so the next poll re-detects these deltas.
            SNAPSHOT_PENDING=1
        fi
    else
        echo "[heartbeat] $(date -u '+%Y-%m-%dT%H:%M:%SZ') WARNING: issue fetch failed or returned non-JSON; skipping issue check (snapshot preserved)"
    fi
    
    # Poll PR health (merge conflicts, failing checks, failed deployments)
    # on its own interval, less frequent than issue polling by default
    NOW=$(date +%s)
    if [ $((NOW - LAST_PR_POLL)) -ge "$PR_INTERVAL" ]; then
        echo "[heartbeat] $(date -u '+%Y-%m-%dT%H:%M:%SZ') PR health poll"
        if [ -x "$SCRIPT_DIR/check-pr-health.sh" ]; then
            # Write to a temp file first; a failed check must not be
            # indistinguishable from "no PR health issues".
            if "$SCRIPT_DIR/check-pr-health.sh" "$OWNER" "$REPO" > "$PR_HEALTH_FILE.tmp" 2>/dev/null \
                && jq -e 'type == "object"' > /dev/null < "$PR_HEALTH_FILE.tmp"; then
                mv "$PR_HEALTH_FILE.tmp" "$PR_HEALTH_FILE"
            else
                rm -f "$PR_HEALTH_FILE.tmp"
                echo "Warning: PR health check failed; keeping previous $PR_HEALTH_FILE"
            fi
            if [ -f "$PR_HEALTH_FILE" ]; then
                CONFLICT_COUNT=$(jq '.conflicts | length' "$PR_HEALTH_FILE" 2>/dev/null || echo 0)
                CHECK_COUNT=$(jq '.failing_checks | length' "$PR_HEALTH_FILE" 2>/dev/null || echo 0)
                DEPLOY_COUNT=$(jq '.failed_deployments | length' "$PR_HEALTH_FILE" 2>/dev/null || echo 0)
                echo "PR health: $CONFLICT_COUNT conflicts, $CHECK_COUNT failing checks, $DEPLOY_COUNT failed deployments"
                # Edge-triggered wake: fingerprint the detected item set and
                # compare it with the last acknowledged set. These conditions
                # are level-triggered (a failing check awaiting a human stays
                # failing), so without this diff every PR_INTERVAL would
                # re-fire a paid cycle for the same unchanged set.
                PR_HEALTH_NORM=$(jq -cS '[(.conflicts // [])[], (.failing_checks // [])[], (.failed_deployments // [])[]] | sort' \
                    "$PR_HEALTH_FILE" 2>/dev/null || echo '[]')
                PR_HEALTH_SEEN_PREV=$(cat "$PR_HEALTH_SEEN_FILE" 2>/dev/null || true)
                if [ "$((CONFLICT_COUNT + CHECK_COUNT + DEPLOY_COUNT))" -gt 0 ]; then
                    echo "PR health issues detected - see $PR_HEALTH_FILE"
                    echo "TODO: Spawn a single PR-maintenance subagent (see pr-maintenance-prompt-template.md) if one is not already running"
                    if [ "$PR_HEALTH_NORM" != "$PR_HEALTH_SEEN_PREV" ]; then
                        WAKE_REASONS="${WAKE_REASONS:+$WAKE_REASONS; }pr-health(${CONFLICT_COUNT} conflicts, ${CHECK_COUNT} failing checks, ${DEPLOY_COUNT} failed deployments)"
                    fi
                fi
                PR_HEALTH_NORM_PENDING="$PR_HEALTH_NORM"
            fi
        else
            echo "Warning: check-pr-health.sh not found or not executable in $SCRIPT_DIR"
        fi

        # Unreviewed-PR detection on the same cadence (Phase 7 of the skill).
        # Read-only; feeds the wake-up trigger and .unreviewed-prs.json.
        if [ -x "$SCRIPT_DIR/check-unreviewed-prs.sh" ]; then
            if "$SCRIPT_DIR/check-unreviewed-prs.sh" "$OWNER" "$REPO" "$STATE_FILE" > "$UNREVIEWED_FILE.tmp" 2>/dev/null \
                && jq -e 'type == "object"' > /dev/null < "$UNREVIEWED_FILE.tmp"; then
                mv "$UNREVIEWED_FILE.tmp" "$UNREVIEWED_FILE"
                UNREVIEWED_COUNT=$(jq '.unreviewed_prs | length' "$UNREVIEWED_FILE" 2>/dev/null || echo 0)
                echo "Unreviewed PRs: $UNREVIEWED_COUNT (see $UNREVIEWED_FILE)"
                # Edge-triggered wake, same semantics as PR health above:
                # only a change in the unreviewed-PR set re-fires a cycle.
                UNREVIEWED_NORM=$(jq -cS '[.unreviewed_prs // [] | .[]] | sort_by(.number)' \
                    "$UNREVIEWED_FILE" 2>/dev/null || echo '[]')
                UNREVIEWED_SEEN_PREV=$(cat "$UNREVIEWED_SEEN_FILE" 2>/dev/null || true)
                if [ "$UNREVIEWED_COUNT" -gt 0 ]; then
                    echo "Unreviewed PRs detected - review subagent needed (see pr-review-prompt-template.md)"
                    if [ "$UNREVIEWED_NORM" != "$UNREVIEWED_SEEN_PREV" ]; then
                        WAKE_REASONS="${WAKE_REASONS:+$WAKE_REASONS; }unreviewed-prs($UNREVIEWED_COUNT)"
                    fi
                fi
                UNREVIEWED_NORM_PENDING="$UNREVIEWED_NORM"
            else
                rm -f "$UNREVIEWED_FILE.tmp"
                echo "Warning: unreviewed-PR check failed; keeping previous $UNREVIEWED_FILE"
            fi
            jq --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.last_unreviewed_prs_poll = $time' "$STATE_FILE" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
        fi
        LAST_PR_POLL=$NOW
        jq --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.last_pr_health_poll = $time' "$STATE_FILE" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
    fi

    # Event-driven wake-up: invoke a one-shot orchestrator cycle when any
    # delta was detected this iteration (no-op unless ORCHESTRATOR_WAKEUP=1).
    if [ -n "$WAKE_REASONS" ]; then
        run_wakeup_cycle "$WAKE_REASONS"
    fi

    # Commit detection baselines only when the pending wake was consumed
    # (a cycle was actually launched), wake-up is disabled, or nothing was
    # pending. If a wake was requested but skipped — e.g. flock contention
    # or a missing devin binary — the baselines stay put so the next poll
    # re-detects the same deltas instead of losing them.
    if [ -z "$WAKE_REASONS" ] || [ "$WAKEUP_ENABLED" != "1" ] || [ "$WAKE_CYCLE_INVOKED" = "1" ]; then
        if [ -n "$SNAPSHOT_PENDING" ]; then
            write_issue_snapshot "$ISSUES"
        fi
        if [ -n "$PR_HEALTH_NORM_PENDING" ]; then
            printf '%s\n' "$PR_HEALTH_NORM_PENDING" > "$PR_HEALTH_SEEN_FILE"
        fi
        if [ -n "$UNREVIEWED_NORM_PENDING" ]; then
            printf '%s\n' "$UNREVIEWED_NORM_PENDING" > "$UNREVIEWED_SEEN_FILE"
        fi
    elif [ "$WAKEUP_ENABLED" = "1" ]; then
        echo "[heartbeat] wake-up skipped; baselines held so pending deltas re-fire on the next poll"
    fi

    # Update last poll time
    jq --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.last_poll = $time' "$STATE_FILE" > "$STATE_FILE.tmp" && mv "$STATE_FILE.tmp" "$STATE_FILE"
    
    echo "Next poll in ${INTERVAL} seconds..."
    sleep "$INTERVAL"
done
