#!/bin/bash
# Launch a Tier-A external subagent CLI headless inside a worktree, enforce
# backend-health cooldowns from the orchestrator state file, and record the
# outcome (success/failure class/cooldown) back into backend_health.
#
# Usage:
#   ./run-external-subagent.sh --backend <cursor|kiro|agy|copilot> \
#       --worktree <path> --prompt-file <file> \
#       [--model <model>] [--timeout <seconds>] [--kill-after <seconds>] \
#       [--output <file>] [--state-file <path>] [--extra-args "<args>"] \
#       [--sandbox <none|auto|bwrap|firejail>] [--env-scrub <on|off>] \
#       [--dry-run]
#
# Defaults: --timeout 1800, --kill-after 30, --state-file .orchestrator-state.json,
#           --output <worktree>/.subagent-<backend>-<epoch>.out,
#           --sandbox from $SUBAGENT_SANDBOX or "none",
#           --env-scrub from $SUBAGENT_ENV_SCRUB or "on"
#
# Security guardrails (see threat-model.md):
#   * Env scrubbing: the backend CLI runs with `env -i` plus an allowlist
#     (PATH/HOME/locale/proxy/git-ssh plumbing/backend API keys). Unrelated
#     secrets in the orchestrator's environment (AWS_*, NPM_TOKEN, etc.) are
#     NOT passed to the vendor CLI. Extra vars: $SUBAGENT_ENV_PASSTHROUGH
#     (colon-separated names) or --env-scrub off to disable entirely.
#   * OS sandbox: --sandbox bwrap wraps the run in a bubblewrap namespace
#     (unshared user/pid ns, shared net, system dirs read-only, worktree+HOME
#     read-write, tmpfs /tmp). "auto" picks bwrap, then firejail, else none.
#     This is best-effort filesystem isolation — see threat-model.md for the
#     residual credential-exposure trade-off.
#   * Output path: --output must resolve inside --worktree; symlinks are
#     rejected so a pre-planted link cannot redirect captured output.
#   * timeout -k: SIGKILL follows SIGTERM after --kill-after seconds.
#   * State integrity: backend_health read-modify-write runs under flock on
#     <state-file>.lock so concurrent dispatches cannot lose each other's
#     cooldown/failure updates.
#   * Dispatch guardrails: optional .dispatch_policy.<backend> in the state
#     file — {"daily_budget": N, "max_concurrent": M}. daily_budget counts
#     today's "external-subagent-dispatch" audit events; max_concurrent counts
#     state-file active_subagents entries with status "running". Unset =
#     unlimited (permissive default preserved).
#   * Audit trail: every real dispatch and completion appends a JSON-lines
#     event via log-event.sh (backend, prompt sha256, worktree, output,
#     sandbox mode, exit class) to $ORCHESTRATOR_EVENTS_LOG or
#     <state-file-dir>/.orchestrator-events.log.
#   * Suspicious output: the captured output tail is scanned for credential-
#     shaped strings (GitHub/OpenAI/Anthropic/AWS key patterns, private-key
#     blocks, Slack tokens). Matches set health.suspicious_output=true and
#     log an error event — a circuit-breaker signal for the orchestrator;
#     they do NOT change cooldown math (false positives are possible).
#
# Exit codes:
#   0  subagent completed (see JSON summary on stdout); also --dry-run success
#   1  subagent CLI exited non-zero for a non-timeout reason
#      (the CLI's original exit code is in the JSON "exit_code" field)
#   2  backend CLI not installed
#   3  backend in cooldown/unavailable/budget-limited per state file,
#      or state lock could not be acquired (not dispatched)
#   4  bad arguments / missing prompt file or worktree / output path invalid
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
# with cooldown_until set; a single auth failure marks it unavailable
# immediately (auth always requires human action to clear). A single
# quota_exceeded applies an immediate cooldown (first-step backoff) but the
# backend recovers automatically once cooldown_until passes — quota exhaustion
# is expected and temporary, not a broken backend.
#
# Requirements: bash, jq, timeout (coreutils), the backend CLI installed and
# authenticated (see external-agent-configs.md). Credential values are never
# read or printed by this script.

set -u

BACKEND="" WORKTREE="" PROMPT_FILE="" MODEL="" TIMEOUT=1800 OUTPUT="" EXTRA_ARGS=""
STATE_FILE=".orchestrator-state.json"
KILL_AFTER="${SUBAGENT_KILL_AFTER:-30}"
SANDBOX="${SUBAGENT_SANDBOX:-none}"
ENV_SCRUB="${SUBAGENT_ENV_SCRUB:-on}"
DRY_RUN=0

usage() {
    awk 'NR>1 && /^# Exit codes/{exit} NR>1{print}' "$0" >&2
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
        --kill-after)  KILL_AFTER=$2; shift 2 ;;
        --sandbox)     SANDBOX=$2; shift 2 ;;
        --env-scrub)   ENV_SCRUB=$2; shift 2 ;;
        --dry-run)     DRY_RUN=1; shift ;;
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
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STATE_LOCK="${STATE_FILE}.lock"
# Audit log lives next to the state file (or $ORCHESTRATOR_EVENTS_LOG override)
# so it lands in the same trust domain as the orchestrator's other state.
LOG_FILE="${ORCHESTRATOR_EVENTS_LOG:-$(dirname "$STATE_FILE")/.orchestrator-events.log}"

# --- Validate new option values early ---
case "$SANDBOX" in
    none|auto|bwrap|firejail) ;;
    *) echo "Error: --sandbox must be none|auto|bwrap|firejail (got '$SANDBOX')" >&2; exit 4 ;;
esac
case "$ENV_SCRUB" in
    on|off) ;;
    *) echo "Error: --env-scrub must be on|off (got '$ENV_SCRUB')" >&2; exit 4 ;;
esac
case "$KILL_AFTER" in
    ''|*[!0-9]*) echo "Error: --kill-after must be a non-negative integer" >&2; exit 4 ;;
esac
case "$TIMEOUT" in
    ''|*[!0-9]*) echo "Error: --timeout must be a non-negative integer" >&2; exit 4 ;;
esac

# Prompt hash for the audit trail — never log prompt content itself.
PROMPT_SHA=""
if command -v sha256sum &>/dev/null; then
    PROMPT_SHA=$(sha256sum "$PROMPT_FILE" | awk '{print $1}')
elif command -v shasum &>/dev/null; then
    PROMPT_SHA=$(shasum -a 256 "$PROMPT_FILE" | awk '{print $1}')
fi

# --- Env scrubbing: build the allowlisted environment for the child ---
# Names only are ever inspected; values are passed through opaquely and are
# never logged. The allowlist covers what vendor CLIs need to run and auth
# (PATH/HOME/locale/proxy/git plumbing/backend API keys) while dropping
# unrelated secrets (cloud creds, npm/pypi tokens, etc.).
ENV_ARGS=()
ENV_NAMES=()
if [ "$ENV_SCRUB" = "on" ]; then
    while IFS= read -r _name; do
        case "$_name" in
            HOME|PATH|USER|LOGNAME|SHELL|LANG|LC_ALL|LC_CTYPE|TERM|COLORTERM|TMPDIR|\
            HTTP_PROXY|HTTPS_PROXY|NO_PROXY|http_proxy|https_proxy|no_proxy|\
            SSL_CERT_FILE|SSL_CERT_DIR|REQUESTS_CA_BUNDLE|CURL_CA_BUNDLE|NODE_EXTRA_CA_CERTS|\
            GH_TOKEN|GITHUB_TOKEN|GH_ENTERPRISE_TOKEN|\
            SSH_AUTH_SOCK|SSH_AGENT_PID|\
            CURSOR_API_KEY|KIRO_API_KEY|JULES_API_KEY|GEMINI_API_KEY|GOOGLE_API_KEY|\
            GOOGLE_APPLICATION_CREDENTIALS|OPENAI_API_KEY|ANTHROPIC_API_KEY)
                ENV_ARGS+=("$_name=${!_name}")
                ENV_NAMES+=("$_name")
                ;;
            GIT_*|XDG_*)
                # git plumbing (GIT_SSH_COMMAND, GIT_CONFIG_*, askpass) and
                # XDG base dirs are config, not bulk secrets.
                ENV_ARGS+=("$_name=${!_name}")
                ENV_NAMES+=("$_name")
                ;;
        esac
    done < <(compgen -e | sort -u)
    # Operator escape hatch: extra var NAMES (colon-separated), values still
    # come from this process's environment and are never printed.
    if [ -n "${SUBAGENT_ENV_PASSTHROUGH:-}" ]; then
        _old_ifs=$IFS; IFS=':'
        for _v in $SUBAGENT_ENV_PASSTHROUGH; do
            if [ -n "$_v" ] && [ "${!_v+x}" = "x" ]; then
                ENV_ARGS+=("$_v=${!_v}")
                ENV_NAMES+=("$_v")
            fi
        done
        IFS=$_old_ifs
    fi
else
    # Scrub disabled: pass the environment through unchanged (documented
    # escape hatch for backends with unusual auth env requirements).
    ENV_ARGS=()
fi

# --- Resolve effective sandbox ---
SANDBOX_EFFECTIVE="$SANDBOX"
SANDBOX_NOTE=""
if [ "$SANDBOX" = "auto" ]; then
    if command -v bwrap &>/dev/null; then SANDBOX_EFFECTIVE="bwrap"
    elif command -v firejail &>/dev/null; then SANDBOX_EFFECTIVE="firejail"
    else SANDBOX_EFFECTIVE="none"; SANDBOX_NOTE="no bwrap/firejail found; ran unsandboxed"; fi
elif [ "$SANDBOX" = "bwrap" ] && ! command -v bwrap &>/dev/null; then
    echo "Error: --sandbox bwrap requested but bwrap is not installed" >&2; exit 4
elif [ "$SANDBOX" = "firejail" ] && ! command -v firejail &>/dev/null; then
    echo "Error: --sandbox firejail requested but firejail is not installed" >&2; exit 4
fi

# Audit helper: appends via the committed log-event.sh; never fails the run.
audit_event() {  # $1 = event name, $2 = details JSON
    ORCHESTRATOR_EVENTS_LOG="$LOG_FILE" \
        "$SCRIPT_DIR/log-event.sh" action "$1" "$2" >/dev/null 2>&1 || true
}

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
# The read runs under the same flock used for state updates so the gate
# cannot observe a half-written entry. Fails closed on lock timeout.
COOLDOWN_UNTIL="" BACKEND_STATUS="unknown" CONSEC_FAILS=0
if [ -f "$STATE_FILE" ]; then
    exec 9>"$STATE_LOCK"
    if ! flock -w 10 9; then
        jq -nc --arg b "$BACKEND" \
            '{backend:$b, dispatched:false, reason:"state_lock_timeout", cooldown_until:null, status:"unknown", exit_code:null}'
        exit 3
    fi
    ENTRY=$(jq -c ".backend_health.$BACKEND // empty" "$STATE_FILE" 2>/dev/null || true)
    exec 9>&-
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

# --- Dispatch guardrails: per-backend daily budget + concurrency cap ---
# Optional .dispatch_policy.<backend> = {"daily_budget":N,"max_concurrent":M}
# in the state file. Unset fields mean unlimited (permissive default).
if [ -f "$STATE_FILE" ]; then
    POLICY=$(jq -c ".dispatch_policy.$BACKEND // {}" "$STATE_FILE" 2>/dev/null || echo '{}')
    DAILY_BUDGET=$(echo "$POLICY" | jq -r '.daily_budget // empty')
    MAX_CONCURRENT=$(echo "$POLICY" | jq -r '.max_concurrent // empty')

    if [ -n "$DAILY_BUDGET" ] && [ -f "$LOG_FILE" ]; then
        TODAY_UTC=$(date -u +%F)
        DISPATCHES_TODAY=$(jq -r --arg b "$BACKEND" --arg d "$TODAY_UTC" \
            'select(.type=="action" and .details.event=="external-subagent-dispatch"
                    and .details.backend==$b and (.timestamp[0:10]==$d)) | 1' \
            "$LOG_FILE" 2>/dev/null | wc -l | tr -d ' ')
        if [ "${DISPATCHES_TODAY:-0}" -ge "$DAILY_BUDGET" ]; then
            jq -nc --arg b "$BACKEND" --argjson used "${DISPATCHES_TODAY:-0}" --argjson budget "$DAILY_BUDGET" \
                '{backend:$b, dispatched:false, reason:"daily_budget_exceeded",
                  dispatches_today:$used, daily_budget:$budget, exit_code:null}'
            exit 3
        fi
    fi

    if [ -n "$MAX_CONCURRENT" ]; then
        RUNNING_COUNT=$(jq -r --arg b "$BACKEND" \
            '[(.active_subagents // [])[]? | select(.backend==$b and .status=="running")] | length' \
            "$STATE_FILE" 2>/dev/null || echo 0)
        if [ "${RUNNING_COUNT:-0}" -ge "$MAX_CONCURRENT" ]; then
            jq -nc --arg b "$BACKEND" --argjson running "${RUNNING_COUNT:-0}" --argjson max "$MAX_CONCURRENT" \
                '{backend:$b, dispatched:false, reason:"concurrency_limit",
                  running:$running, max_concurrent:$max, exit_code:null}'
            exit 3
        fi
    fi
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

# --- Output-path validation ---
# Captured output must stay inside the worktree: a pre-planted symlink or a
# --output path escaping the worktree could otherwise redirect writes (or let
# a compromised agent overwrite arbitrary files the user can reach).
if [ -L "$OUTPUT" ] || [ -L "$STDERR_FILE" ]; then
    echo "Error: output path '$OUTPUT' is a symlink; refusing to write through it" >&2
    exit 4
fi
# Portable physical-path resolution (realpath -m is GNU-only): resolve the
# parent dir physically, then append the basename. Good enough for the
# worktree-containment check since both paths' parents exist.
resolve_path() {
    local p=$1 d b
    d=$(dirname -- "$p"); b=$(basename -- "$p")
    (cd "$d" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$b") || printf '%s' "$p"
}
WORKTREE_REAL=$(resolve_path "$WORKTREE")
OUTPUT_REAL=$(resolve_path "$OUTPUT")
case "$OUTPUT_REAL" in
    "$WORKTREE_REAL"|"$WORKTREE_REAL"/*) ;;
    *) echo "Error: --output '$OUTPUT' resolves outside worktree '$WORKTREE'" >&2; exit 4 ;;
esac

# --- Dry-run: report the resolved plan without dispatching ---
if [ "$DRY_RUN" = "1" ]; then
    TIMEOUT_CMD="timeout"
    [ "$KILL_AFTER" != "0" ] && [ -n "$KILL_AFTER" ] && TIMEOUT_CMD="timeout -k ${KILL_AFTER}"
    ENV_NAMES_JSON=$(jq -nc --args '$ARGS.positional' -- ${ENV_NAMES[@]+"${ENV_NAMES[@]}"})
    CMD_JSON=$(jq -nc --args '$ARGS.positional' -- "${CMD[@]}")
    jq -nc \
        --arg backend "$BACKEND" \
        --arg worktree "$WORKTREE" \
        --arg prompt_file "$PROMPT_FILE" \
        --arg prompt_sha256 "$PROMPT_SHA" \
        --arg output_file "$OUTPUT" \
        --arg sandbox "$SANDBOX_EFFECTIVE" \
        --arg sandbox_note "$SANDBOX_NOTE" \
        --argjson env_scrub "$([ "$ENV_SCRUB" = "on" ] && echo true || echo false)" \
        --argjson env_names "$ENV_NAMES_JSON" \
        --argjson cmd "$CMD_JSON" \
        --arg timeout_cmd "$TIMEOUT_CMD" \
        --argjson timeout_s "$TIMEOUT" \
        '{dry_run:true, dispatched:false, reason:"dry_run", backend:$backend,
          worktree:$worktree, prompt_file:$prompt_file, prompt_sha256:$prompt_sha256,
          output_file:$output_file, sandbox:$sandbox, sandbox_note:$sandbox_note,
          env_scrub:$env_scrub, env_names:$env_names,
          would_run:{timeout:$timeout_cmd, timeout_s:$timeout_s, argv:$cmd},
          exit_code:null}'
    exit 0
fi

# --- Audit: dispatch event before launch ---
audit_event "external-subagent-dispatch: $BACKEND" \
    "$(jq -nc --arg b "$BACKEND" --arg sha "$PROMPT_SHA" --arg wt "$WORKTREE" \
        --arg pf "$PROMPT_FILE" --arg out "$OUTPUT" --arg sb "$SANDBOX_EFFECTIVE" \
        --argjson scrub "$([ "$ENV_SCRUB" = "on" ] && echo true || echo false)" \
        '{event:"external-subagent-dispatch", backend:$b, prompt_sha256:$sha,
          prompt_file:$pf, worktree:$wt, output_file:$out, sandbox:$sb, env_scrub:$scrub}')"

# --- Run under timeout inside the worktree ---
# env -i + allowlist (when scrubbing) applies inside any sandbox wrapper too.
if [ "$ENV_SCRUB" = "on" ]; then
    RUN_ENV=(env -i "${ENV_ARGS[@]}")
else
    RUN_ENV=()
fi
if [ "$KILL_AFTER" != "0" ] && [ -n "$KILL_AFTER" ]; then
    RUN_TIMEOUT=(timeout -k "$KILL_AFTER" "$TIMEOUT")
else
    RUN_TIMEOUT=(timeout "$TIMEOUT")
fi

case "$SANDBOX_EFFECTIVE" in
    bwrap)
        # Best-effort OS isolation: private user/pid ns, shared net (the CLI
        # needs API access), system dirs read-only, worktree + HOME rw,
        # tmpfs /tmp. HOME stays rw because vendor CLIs keep auth state there —
        # this bounds writes outside HOME/worktree but is NOT a credential
        # boundary; see threat-model.md.
        BWRAP_ARGS=(bwrap --unshare-all --share-net --die-with-parent \
            --proc /proc --dev /dev --tmpfs /tmp)
        for _d in /usr /bin /sbin /lib /lib64 /lib32 /etc /opt /run; do
            [ -d "$_d" ] && BWRAP_ARGS+=(--ro-bind "$_d" "$_d")
        done
        [ -n "$HOME" ] && [ "$HOME" != "/" ] && [ -d "$HOME" ] && BWRAP_ARGS+=(--bind "$HOME" "$HOME")
        BWRAP_ARGS+=(--bind "$WORKTREE_REAL" "$WORKTREE_REAL" --chdir "$WORKTREE_REAL")
        ;;
    firejail)
        # firejail's default profile is permissive; --private-tmp at least
        # isolates /tmp. Treat as weaker than bwrap — prefer bwrap.
        SANDBOX_PREFIX=(firejail --quiet --private-tmp)
        ;;
    *) SANDBOX_PREFIX=() ;;
esac
if [ "$SANDBOX_EFFECTIVE" = "bwrap" ]; then
    SANDBOX_PREFIX=("${BWRAP_ARGS[@]}" --)
fi

(
    cd "$WORKTREE" || exit 4
    ${SANDBOX_PREFIX[@]+"${SANDBOX_PREFIX[@]}"} ${RUN_ENV[@]+"${RUN_ENV[@]}"} \
        "${RUN_TIMEOUT[@]}" "${CMD[@]}"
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

# --- Suspicious-output circuit breaker ---
# Scan the captured output tail for credential-shaped strings. A match does
# NOT change cooldown math (task output can legitimately echo key formats),
# but it flags the run for orchestrator/human review via health + audit log.
SUSPICIOUS_OUTPUT=false
if tail -c 200000 "$OUTPUT" "$STDERR_FILE" 2>/dev/null | \
    grep -Eq 'ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY|xox[baprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9_-]{20,}'; then
    SUSPICIOUS_OUTPUT=true
fi

# --- Audit: completion event ---
audit_event "external-subagent-complete: $BACKEND ($FAILURE_CLASS)" \
    "$(jq -nc --arg b "$BACKEND" --arg sha "$PROMPT_SHA" --arg wt "$WORKTREE" \
        --argjson ec "$EXIT_CODE" --arg fc "$FAILURE_CLASS" --argjson dur "$DURATION" \
        --arg out "$OUTPUT" --argjson susp "$SUSPICIOUS_OUTPUT" \
        '{event:"external-subagent-complete", backend:$b, prompt_sha256:$sha,
          worktree:$wt, output_file:$out, exit_code:$ec, failure_class:$fc,
          duration_s:$dur, suspicious_output:$susp}')"
if [ "$SUSPICIOUS_OUTPUT" = "true" ]; then
    audit_event "error: suspicious output pattern in $BACKEND dispatch" \
        "$(jq -nc --arg b "$BACKEND" --arg sha "$PROMPT_SHA" --arg out "$OUTPUT" \
            '{event:"suspicious-output", backend:$b, prompt_sha256:$sha, output_file:$out}')"
fi

# --- Update backend_health in the state file ---
# The whole read-modify-write runs under flock on <state-file>.lock so two
# concurrent dispatches cannot lose each other's cooldown/failure updates.
HEALTH_JSON="{}"
if [ -f "$STATE_FILE" ]; then
    exec 9>"$STATE_LOCK"
    if ! flock -w 30 9; then
        echo "Warning: could not acquire state lock $STATE_LOCK within 30s; health update may race" >&2
    fi
    PREV=$(jq -c ".backend_health.$BACKEND // {}" "$STATE_FILE" 2>/dev/null || echo '{}')
    NOW=$(NOW_ISO)

    if [ "$FAILURE_CLASS" = "none" ]; then
        HEALTH_JSON=$(jq -nc --argjson prev "$PREV" --arg now "$NOW" --argjson susp "$SUSPICIOUS_OUTPUT" \
            '$prev + {status:"healthy", consecutive_failures:0, last_success_at:$now,
                     last_failure_at:($prev.last_failure_at // null),
                     last_error:null, cooldown_until:null, probed_at:$now,
                     suspicious_output:$susp}')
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
            --argjson fails "$NEW_FAILS" --arg err "$ERR_SNIP" --argjson susp "$SUSPICIOUS_OUTPUT" \
            '$prev + {status:$status, consecutive_failures:$fails,
                     last_failure_at:$now, last_error:{class:$reason, snippet:$err},
                     cooldown_until:(if $cooldown == "" then null else $cooldown end),
                     probed_at:$now, suspicious_output:$susp}')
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
    exec 9>&-   # release state lock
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
    --arg sandbox "$SANDBOX_EFFECTIVE" \
    --argjson env_scrub "$([ "$ENV_SCRUB" = "on" ] && echo true || echo false)" \
    --arg prompt_sha256 "$PROMPT_SHA" \
    --argjson suspicious_output "$SUSPICIOUS_OUTPUT" \
    '{backend:$backend, exit_code:$exit_code, failure_class:$failure_class,
      output_file:$output_file, stderr_file:$stderr_file,
      duration_s:$duration_s, dispatched:true, health:$health,
      sandbox:$sandbox, env_scrub:$env_scrub, prompt_sha256:$prompt_sha256,
      suspicious_output:$suspicious_output}'

# Map the CLI's exit code into the non-colliding wrapper range: 0 for a clean
# CLI exit, 124 for timeout, 1 for any other non-zero CLI exit. Codes 2/3/4/124
# are reserved for wrapper conditions above, so the raw CLI code is only
# available via the JSON summary's "exit_code" field.
case "$EXIT_CODE" in
    0)   exit 0 ;;
    124) exit 124 ;;
    *)   exit 1 ;;
esac
