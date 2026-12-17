#!/bin/bash
# Launch a Tier-A external subagent CLI headless inside a worktree, enforce
# backend-health cooldowns from the orchestrator state file, and record the
# outcome (success/failure class/cooldown) back into backend_health.
#
# Usage:
#   ./run-external-subagent.sh --backend <cursor|kiro|agy|copilot> \
#       --worktree <path> --prompt-file <file> \
#       [--model <model>] [--timeout <seconds>] [--output <file>] \
#       [--state-file <path>] [--extra-args "<args>"]
#
# Defaults: --timeout 1800, --state-file .orchestrator-state.json,
#           --output <worktree>/.subagent-<backend>-<epoch>.out
#
# Exit codes:
#   0  subagent completed (see JSON summary on stdout)
#   1  subagent CLI exited non-zero for a non-timeout reason
#      (the CLI's original exit code is in the JSON "exit_code" field)
#   2  backend CLI not installed
#   3  backend in cooldown/unavailable per state file (not dispatched)
#   4  bad arguments / missing prompt file or worktree
#   124 subagent timed out (also reported in JSON summary)
#
# The JSON summary on stdout is the contract for the orchestrator:
#   {"backend","exit_code","failure_class","output_file","stderr_file",
#    "duration_s","dispatched":true|false,"health":{...updated entry...}}
#
# Failure classification (scans captured stderr tail only — vendor CLIs
# surface auth/quota errors on stderr; matching stdout would false-positive
# on task output that legitimately mentions HTTP codes, auth, or quotas):
#   auth            -> cooldown 24h, status "unavailable", last_error "auth"
#   quota_exceeded  -> exponential backoff 15m->30m->1h->2h->4h->6h(cap),
#                      reason "rate_limited"/"quota_exceeded"
#   transient       -> exponential backoff 15m->30m->1h(cap)
#   timeout         -> treated as transient
#   task_failure    -> NOT recorded against backend health (exit 0 path only
#                      reaches here for CLI-level failure; a subagent that ran
#                      and reported failure still exits the CLI 0 in most cases)
# After 3 consecutive failures of any class the backend is marked "unavailable"
# with cooldown_until set; a single auth or quota error marks it unavailable
# immediately (auth always requires human action to clear).
#
# Requirements: bash, jq, timeout (coreutils), the backend CLI installed and
# authenticated (see external-agent-configs.md). Credential values are never
# read or printed by this script.

set -u

BACKEND="" WORKTREE="" PROMPT_FILE="" MODEL="" TIMEOUT=1800 OUTPUT="" EXTRA_ARGS=""
STATE_FILE=".orchestrator-state.json"

usage() {
    sed -n '2,20p' "$0" >&2
    exit 4
}

while [ $# -gt 0 ]; do
    case "$1" in
        --backend)     BACKEND=$2; shift 2 ;;
        --worktree)    WORKTREE=$2; shift 2 ;;
        --prompt-file) PROMPT_FILE=$2; shift 2 ;;
        --model)       MODEL=$2; shift 2 ;;
        --timeout)     TIMEOUT=$2; shift 2 ;;
        --output)      OUTPUT=$2; shift 2 ;;
        --state-file)  STATE_FILE=$2; shift 2 ;;
        --extra-args)  EXTRA_ARGS=$2; shift 2 ;;
        *) usage ;;
    esac
done

[ -n "$BACKEND" ] && [ -n "$WORKTREE" ] && [ -n "$PROMPT_FILE" ] || usage
[ -d "$WORKTREE" ] || { echo "Error: worktree '$WORKTREE' not found" >&2; exit 4; }
[ -f "$PROMPT_FILE" ] || { echo "Error: prompt file '$PROMPT_FILE' not found" >&2; exit 4; }

case "$BACKEND" in
    cursor|kiro|agy|copilot) ;;
    *) echo "Error: unknown backend '$BACKEND' (expected cursor|kiro|agy|copilot)" >&2; exit 4 ;;
esac

if ! command -v jq &> /dev/null; then
    echo "Error: jq is not installed." >&2; exit 4
fi

NOW_ISO() { date -u +%Y-%m-%dT%H:%M:%SZ; }
EPOCH=$(date -u +%s)

# --- Resolve binary ---
resolve_bin() {
    case "$1" in
        cursor)  if command -v agent &>/dev/null; then echo agent; elif command -v cursor-agent &>/dev/null; then echo cursor-agent; fi ;;
        # Only kiro-cli: bare `kiro` is the Kiro IDE launcher, not the agent CLI.
        kiro)    if command -v kiro-cli &>/dev/null; then echo kiro-cli; fi ;;
        agy)     if command -v agy &>/dev/null; then echo agy; fi ;;
        copilot) if command -v copilot &>/dev/null; then echo copilot; fi ;;
    esac
}
BIN=$(resolve_bin "$BACKEND")

# --- Cooldown gate: never dispatch to a backend in cooldown/unavailable ---
COOLDOWN_UNTIL="" BACKEND_STATUS="unknown" CONSEC_FAILS=0
if [ -f "$STATE_FILE" ]; then
    ENTRY=$(jq -c ".backend_health.$BACKEND // empty" "$STATE_FILE" 2>/dev/null || true)
    if [ -n "$ENTRY" ]; then
        BACKEND_STATUS=$(echo "$ENTRY" | jq -r '.status // "unknown"')
        CONSEC_FAILS=$(echo "$ENTRY" | jq -r '.consecutive_failures // 0')
        COOLDOWN_UNTIL=$(echo "$ENTRY" | jq -r '.cooldown_until // empty')
    fi
fi
if [ -n "$COOLDOWN_UNTIL" ]; then
    CU_EPOCH=$(date -u -d "$COOLDOWN_UNTIL" +%s 2>/dev/null || echo 0)
    if [ "$CU_EPOCH" -gt "$EPOCH" ]; then
        jq -nc --arg b "$BACKEND" --arg until "$COOLDOWN_UNTIL" --arg status "$BACKEND_STATUS" \
            '{backend:$b, dispatched:false, reason:"cooldown", cooldown_until:$until, status:$status, exit_code:null}'
        exit 3
    fi
elif [ "$BACKEND_STATUS" = "unavailable" ]; then
    jq -nc --arg b "$BACKEND" --arg status "$BACKEND_STATUS" \
        '{backend:$b, dispatched:false, reason:"unavailable", cooldown_until:null, status:$status, exit_code:null}'
    exit 3
fi

if [ -z "$BIN" ]; then
    jq -nc --arg b "$BACKEND" \
        '{backend:$b, dispatched:false, reason:"not_installed", exit_code:null}'
    exit 2
fi

# --- Build the headless command (arrays keep prompt quoting safe) ---
PROMPT=$(cat "$PROMPT_FILE")

case "$BACKEND" in
    cursor)
        # --force allows unattended writes; permissions.deny still applies.
        # --sandbox enabled adds OS-level isolation where supported.
        CMD=($BIN -p "$PROMPT" --output-format json --force --sandbox enabled)
        ;;
    kiro)
        # --no-interactive headless; --trust-all-tools required for unattended
        # runs (no human to approve); scope risk is controlled by Kiro steering/
        # permissions config — see external-agent-configs.md.
        CMD=($BIN chat --no-interactive "$PROMPT" --trust-all-tools --output-format stream-json)
        ;;
    agy)
        # agy -p print mode; permissions come from settings agentMode/permissions.
        CMD=($BIN -p "$PROMPT")
        ;;
    copilot)
        CMD=($BIN -p "$PROMPT")
        ;;
esac
if [ -n "$MODEL" ]; then
    case "$BACKEND" in
        cursor|copilot) CMD+=(--model "$MODEL") ;;
        *)             CMD+=(--model "$MODEL") ;;  # accepted by all four; harmless if ignored
    esac
fi
# shellcheck disable=SC2206
[ -n "$EXTRA_ARGS" ] && CMD+=($EXTRA_ARGS)

EPOCH_RUN=$(date -u +%s)
[ -z "$OUTPUT" ] && OUTPUT="$WORKTREE/.subagent-${BACKEND}-${EPOCH_RUN}.out"
STDERR_FILE="${OUTPUT}.stderr"

# --- Run under timeout inside the worktree ---
(
    cd "$WORKTREE" || exit 4
    timeout "$TIMEOUT" "${CMD[@]}"
) > "$OUTPUT" 2> "$STDERR_FILE"
EXIT_CODE=$?
DURATION=$(( $(date -u +%s) - EPOCH_RUN ))

# --- Classify outcome ---
FAILURE_CLASS="none"
if [ "$EXIT_CODE" -eq 0 ]; then
    FAILURE_CLASS="none"
elif [ "$EXIT_CODE" -eq 124 ]; then
    FAILURE_CLASS="transient"   # timeout
    EXIT_CODE=124
else
    TAIL=$(tail -c 8000 "$STDERR_FILE" 2>/dev/null)
    if echo "$TAIL" | grep -Eiq 'unauthorized|authentication required|not authenticated|invalid[ _-]?(api[ _-]?)?key|401|403|login required|please log ?in|credentials? (expired|invalid|missing)'; then
        FAILURE_CLASS="auth"
    elif echo "$TAIL" | grep -Eiq 'rate.?limit|quota|usage limit|too many requests|429|insufficient[ _-]?(credits|quota)|credits? exhausted|billing|payment required|402'; then
        FAILURE_CLASS="quota_exceeded"
    else
        FAILURE_CLASS="transient"
    fi
fi

# --- Update backend_health in the state file ---
HEALTH_JSON="{}"
if [ -f "$STATE_FILE" ]; then
    PREV=$(jq -c ".backend_health.$BACKEND // {}" "$STATE_FILE" 2>/dev/null || echo '{}')
    NOW=$(NOW_ISO)

    if [ "$FAILURE_CLASS" = "none" ]; then
        HEALTH_JSON=$(jq -nc --argjson prev "$PREV" --arg now "$NOW" \
            '$prev + {status:"healthy", consecutive_failures:0, last_success_at:$now,
                     last_failure_at:($prev.last_failure_at // null),
                     last_error:null, cooldown_until:null, probed_at:$now}')
    else
        NEW_FAILS=$(( $(echo "$PREV" | jq -r '.consecutive_failures // 0') + 1 ))
        REASON="$FAILURE_CLASS"
        COOLDOWN=""
        NEW_STATUS="degraded"

        if [ "$FAILURE_CLASS" = "auth" ]; then
            # auth requires human action: long cooldown (24h) so it is not
            # retried until someone fixes credentials and resets the entry.
            COOLDOWN=$(date -u -d "+24 hours" +%Y-%m-%dT%H:%M:%SZ)
            NEW_STATUS="unavailable"
        else
            # exponential backoff: 15m,30m,1h,2h,4h,6h cap for quota;
            # 15m,30m,1h cap for transient/timeout
            local_n=$NEW_FAILS
            [ "$local_n" -gt 6 ] && local_n=6
            mins=$(( 15 * (1 << (local_n - 1)) ))
            if [ "$FAILURE_CLASS" != "quota_exceeded" ] && [ "$mins" -gt 60 ]; then mins=60; fi
            [ "$mins" -gt 360 ] && mins=360
            COOLDOWN=$(date -u -d "+${mins} minutes" +%Y-%m-%dT%H:%M:%SZ)
            if [ "$NEW_FAILS" -ge 3 ]; then NEW_STATUS="unavailable"; fi
        fi

        ERR_SNIP=$(tail -c 300 "$STDERR_FILE" "$OUTPUT" 2>/dev/null | tr '\n' ' ' | head -c 200)
        HEALTH_JSON=$(jq -nc --argjson prev "$PREV" --arg now "$NOW" \
            --arg reason "$REASON" --arg cooldown "$COOLDOWN" --arg status "$NEW_STATUS" \
            --argjson fails "$NEW_FAILS" --arg err "$ERR_SNIP" \
            '$prev + {status:$status, consecutive_failures:$fails,
                     last_failure_at:$now, last_error:{class:$reason, snippet:$err},
                     cooldown_until:(if $cooldown == "" then null else $cooldown end),
                     probed_at:$now}')
    fi

    # Merge into state file atomically-ish (write temp + mv)
    TMP_STATE="${STATE_FILE}.tmp.$$"
    if jq --arg b "$BACKEND" --argjson h "$HEALTH_JSON" \
        '.backend_health = ((.backend_health // {}) + {($b): $h})' \
        "$STATE_FILE" > "$TMP_STATE" 2>/dev/null; then
        mv "$TMP_STATE" "$STATE_FILE"
    else
        rm -f "$TMP_STATE"
    fi
fi

# --- Emit summary ---
jq -nc \
    --arg backend "$BACKEND" \
    --argjson exit_code "$EXIT_CODE" \
    --arg failure_class "$FAILURE_CLASS" \
    --arg output_file "$OUTPUT" \
    --arg stderr_file "$STDERR_FILE" \
    --argjson duration_s "$DURATION" \
    --argjson health "$HEALTH_JSON" \
    '{backend:$backend, exit_code:$exit_code, failure_class:$failure_class,
      output_file:$output_file, stderr_file:$stderr_file,
      duration_s:$duration_s, dispatched:true, health:$health}'

# Map the CLI's exit code into the non-colliding wrapper range: 0 for a clean
# CLI exit, 124 for timeout, 1 for any other non-zero CLI exit. Codes 2/3/4/124
# are reserved for wrapper conditions above, so the raw CLI code is only
# available via the JSON summary's "exit_code" field.
case "$EXIT_CODE" in
    0)   exit 0 ;;
    124) exit 124 ;;
    *)   exit 1 ;;
esac
