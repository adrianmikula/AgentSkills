#!/bin/bash
# Provider-mix planning and picking for Tier-A subagent dispatch.
#
# Splits provider selection into a heavy init-time step and a light
# spawn-time step:
#
#   plan   Probe all backends once (via backend-health.sh), compute a
#          selection weight per eligible backend, and store the resulting
#          ratio in the state file under .provider_mix. Run this once per
#          orchestrator start / wake-up cycle — NOT per dispatch.
#   pick   Read only the state file (no probing), choose a backend honoring
#          the stored weights via deficit-round-robin over recent picks,
#          re-check cooldowns/unavailable, record the pick, and emit JSON.
#
# Weight model (documented in Skill.md "Provider mix"):
#   eligible = installed && authed != "no" && !cooldown_active
#              && backend_health.status != "unavailable"
#              && cooldown_until absent or in the past
#   weight_i = quota_remaining_pct_i/100  when a quota probe reports one
#            = equal share               when no backend reports quota
#            (unknown quota treated conservatively: mean of known weights,
#             or equal share if all unknown; clamped to [0.05, 1.0])
#
# Usage:
#   ./provider-mix.sh plan [--state-file <path>]
#   ./provider-mix.sh pick [--state-file <path>]
#
# Optional env:
#   PROVIDER_MIX_WINDOW        recent-picks window for deficit rounding (default 10)
#   PROVIDER_MIX_MAX_AGE_H     provider_mix staleness limit in hours (default 24; 0=never stale)
#   PROVIDER_PREFERENCE_ORDER  comma list breaking pick ties (default "agy,kiro,copilot,cursor")
#
# Exit codes:
#   0  success (pick may still return backend:null with mode "fallback"/"stale"/"none-eligible")
#   4  bad arguments / missing state file / missing jq
#
# Requirements: bash, jq, backend-health.sh in the same directory (plan mode only).

set -u

MODE="${1:-}"
STATE_FILE=".orchestrator-state.json"
[ "${2:-}" = "--state-file" ] && STATE_FILE="${3:-}"

WINDOW="${PROVIDER_MIX_WINDOW:-10}"
MAX_AGE_H="${PROVIDER_MIX_MAX_AGE_H:-24}"
PREFERENCE_ORDER="${PROVIDER_PREFERENCE_ORDER:-devin,agy,kiro,copilot,cursor}"
# Tier-A backends eligible for ratio dispatch. devin is included: its
# availability is the orchestrator harness itself (run_subagent profiles /
# devin -p), not a probed CLI, so plan mode skips its installed/authed gates
# and only honors cooldown/unavailable state. jules stays out — it is
# cloud-async issue-level dispatch, not a worktree subagent backend.
BACKENDS="devin cursor kiro agy copilot"

case "$MODE" in
    plan|pick) ;;
    *) sed -n '2,30p' "$0" >&2; exit 4 ;;
esac

command -v jq &>/dev/null || { echo "Error: jq is not installed." >&2; exit 4; }
[ -f "$STATE_FILE" ] || { echo "Error: state file '$STATE_FILE' not found" >&2; exit 4; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NOW_ISO() { date -u +%Y-%m-%dT%H:%M:%SZ; }
NOW_EPOCH=$(date -u +%s)

# cooldown_active / cooldown_until / status checks against state backend_health
backend_blocked() {  # $1=backend -> 0 if blocked
    local b="$1" entry until_e epoch_now
    epoch_now=$(date -u +%s)
    entry=$(jq -c ".backend_health.$b // {}" "$STATE_FILE" 2>/dev/null || echo '{}')
    [ "$(echo "$entry" | jq -r '.status // "unknown"')" = "unavailable" ] && return 0
    until_e=$(echo "$entry" | jq -r '.cooldown_until // empty')
    if [ -n "$until_e" ]; then
        local ue
        ue=$(date -u -d "$until_e" +%s 2>/dev/null || echo 0)
        [ "$ue" -gt "$epoch_now" ] && return 0
    fi
    return 1
}

# --- plan: probe once, compute weights, write .provider_mix ---
if [ "$MODE" = "plan" ]; then
    PROBE="$SCRIPT_DIR/backend-health.sh"
    [ -f "$PROBE" ] || { echo "Error: $PROBE not found" >&2; exit 4; }

    # Probe emits {probed_at, backends:{...}} on stdout. backend-health.sh
    # takes the state-file path as its only arg so cooldown flags are fresh.
    SNAP=$("$PROBE" "$STATE_FILE" 2>/dev/null || true)

    ELIGIBLE=""
    declare -A QUOTA=()
    for b in $BACKENDS; do
        info=$(echo "$SNAP" | jq -c ".backends.$b // {}")
        cd_active=$(echo "$info" | jq -r '.cooldown_active // false')
        [ "$cd_active" = "true" ] && continue
        backend_blocked "$b" && continue
        if [ "$b" != "devin" ]; then
            # External backends need a probed CLI + auth signal. devin's
            # availability is the harness itself — no installed/authed gate.
            installed=$(echo "$info" | jq -r '.installed // false')
            authed=$(echo "$info" | jq -r '.authed // "no"')
            [ "$installed" = "true" ] || continue
            [ "$authed" = "no" ] && continue
        fi
        ELIGIBLE="$ELIGIBLE $b"
        qp=$(jq -r ".backend_health.$b.quota_remaining_pct // empty" "$STATE_FILE" 2>/dev/null || true)
        [ -n "$qp" ] && QUOTA[$b]="$qp"
    done

    # Compute raw weights.
    declare -A RAW=()
    known_count=0
    for b in $ELIGIBLE; do
        if [ -n "${QUOTA[$b]:-}" ]; then
            w=$(awk -v q="${QUOTA[$b]}" 'BEGIN{w=q/100; if(w<0.05)w=0.05; if(w>1)w=1; print w}')
            RAW[$b]=$w; known_count=$((known_count+1))
        fi
    done
    if [ "$known_count" -eq 0 ] && [ -n "$ELIGIBLE" ]; then
        # No quota signals: equal weights.
        for b in $ELIGIBLE; do RAW[$b]=1; done
    elif [ "$known_count" -gt 0 ]; then
        # Unknown-quota eligible backends get the mean of the known weights.
        mean=$(awk -v n="$known_count" 'BEGIN{s=0} {s+=$1} END{print (n>0?s/n:0.5)}' <<< "$(for b in $ELIGIBLE; do [ -n "${QUOTA[$b]:-}" ] && echo "${RAW[$b]}"; done)")
        for b in $ELIGIBLE; do
            [ -z "${QUOTA[$b]:-}" ] && RAW[$b]=$mean
        done
    fi

    # Normalize to sum 1 (4 decimals), build weights JSON.
    total=0
    for b in $ELIGIBLE; do total=$(awk -v a="$total" -v b="${RAW[$b]}" 'BEGIN{print a+b}'); done
    WEIGHTS="{}"
    if [ "$(awk -v t="$total" 'BEGIN{print (t>0)?1:0}')" = "1" ]; then
        for b in $ELIGIBLE; do
            w=$(awk -v r="${RAW[$b]}" -v t="$total" 'BEGIN{printf "%.4f", r/t}')
            WEIGHTS=$(echo "$WEIGHTS" | jq --arg b "$b" --argjson w "$w" '. + {($b): $w}')
        done
    fi

    # Preserve existing recent_picks; reset only if absent.
    RECENT=$(jq -c '.provider_mix.recent_picks // []' "$STATE_FILE" 2>/dev/null || echo '[]')

    TMP="${STATE_FILE}.tmp.$$"
    if jq --arg now "$(NOW_ISO)" --argjson weights "$WEIGHTS" --argjson recent "$RECENT" \
        --argjson eligible "$(echo "$ELIGIBLE" | jq -R 'split(" ") | map(select(length>0))')" \
        '.provider_mix = {computed_at:$now, weights:$weights, eligible:$eligible, recent_picks:$recent}' \
        "$STATE_FILE" > "$TMP" 2>/dev/null; then
        mv "$TMP" "$STATE_FILE"
    else
        rm -f "$TMP"
        echo "Error: failed to update $STATE_FILE" >&2; exit 4
    fi

    jq -nc --arg now "$(NOW_ISO)" --argjson weights "$WEIGHTS" --argjson eligible "$(echo "$ELIGIBLE" | jq -R 'split(" ") | map(select(length>0))')" \
        '{mode:"plan", computed_at:$now, weights:$weights, eligible:$eligible}'
    exit 0
fi

# --- pick: state-only weighted selection ---
MIX=$(jq -c '.provider_mix // empty' "$STATE_FILE" 2>/dev/null || true)
if [ -z "$MIX" ]; then
    jq -nc '{backend:null, mode:"fallback", reason:"no provider_mix in state file — run plan mode first"}'
    exit 0
fi

COMPUTED_AT=$(echo "$MIX" | jq -r '.computed_at // empty')
if [ -n "$COMPUTED_AT" ] && [ "$MAX_AGE_H" != "0" ]; then
    CA_EPOCH=$(date -u -d "$COMPUTED_AT" +%s 2>/dev/null || echo 0)
    AGE_H=$(( (NOW_EPOCH - CA_EPOCH) / 3600 ))
    if [ "$AGE_H" -ge "$MAX_AGE_H" ]; then
        jq -nc --arg at "$COMPUTED_AT" --argjson age "$AGE_H" \
            '{backend:null, mode:"stale", reason:"provider_mix older than max age", computed_at:$at, age_hours:$age}'
        exit 0
    fi
fi

# Eligible = stored weights ∩ still-not-blocked backends.
RECENT=$(echo "$MIX" | jq -c '.recent_picks // []')
PICKS=""
for b in $(echo "$MIX" | jq -r '.weights | keys[]'); do
    backend_blocked "$b" || PICKS="$PICKS $b"
done
if [ -z "$PICKS" ]; then
    jq -nc '{backend:null, mode:"none-eligible", reason:"all weighted backends are in cooldown/unavailable"}'
    exit 0
fi

# Deficit-round-robin: over the last WINDOW picks, each backend's target
# count is weight*WINDOW; pick the largest deficit. Ties break by
# PROVIDER_PREFERENCE_ORDER. Done in awk to avoid bash string-compare bugs
# on negative scores.
WINDOW_ACTUAL=$WINDOW
[ "$(echo "$RECENT" | jq 'length')" -lt "$WINDOW" ] && WINDOW_ACTUAL=$(echo "$RECENT" | jq 'length')

PREF_CSV=$(echo "$PREFERENCE_ORDER" | tr ',' ' ')

# Build a TSV: backend \t weight \t actual_count, then let awk pick.
PICK_TSV=""
for b in $PICKS; do
    w=$(echo "$MIX" | jq -r --arg b "$b" '.weights[$b] // 0')
    actual=$(echo "$RECENT" | jq --arg b "$b" '[.[] | select(. == $b)] | length')
    PICK_TSV="${PICK_TSV}${b}\t${w}\t${actual}\n"
done

best=$(printf '%b' "$PICK_TSV" | awk -v window="$WINDOW_ACTUAL" -v pref="$PREF_CSV" '
    BEGIN {
        n = split(pref, p, " ")
        for (i = 1; i <= n; i++) rank[p[i]] = i
        best_score = -1e18; best_rank = 1e9; best = ""
    }
    {
        b = $1; w = $2 + 0; actual = $3 + 0
        target = w * window
        score = target - actual
        r = (b in rank) ? rank[b] : 9999
        if (score > best_score || (score == best_score && r < best_rank)) {
            best_score = score; best_rank = r; best = b
        }
    }
    END { print best }')

# Record the pick (cap recent_picks at 50).
NEW_RECENT=$(echo "$RECENT" | jq --arg b "$best" '. + [$b] | .[-50:]')
TMP="${STATE_FILE}.tmp.$$"
if jq --argjson recent "$NEW_RECENT" '.provider_mix.recent_picks = $recent' \
    "$STATE_FILE" > "$TMP" 2>/dev/null; then
    mv "$TMP" "$STATE_FILE"
else
    rm -f "$TMP"
fi

jq -nc --arg b "$best" --argjson weights "$(echo "$MIX" | jq -c '.weights')" \
    --argjson recent "$NEW_RECENT" \
    '{backend:$b, mode:"weighted", weights:$weights, recent_picks:$recent}'
exit 0
