#!/bin/bash
# Probe availability of Tier-A subagent backends and emit a JSON health snapshot.
# Usage: ./backend-health.sh [state-file]
#   state-file: optional path to .orchestrator-state.json (default: .orchestrator-state.json);
#               when present, existing backend_health entries (status, cooldown_until,
#               consecutive_failures, quota fields) are merged into the snapshot.
#
# Output: one JSON object on stdout:
#   {"probed_at": "<ISO8601>", "backends": {"<name>": { ... }, ... }}
#
# Per backend:
#   tier            "A" (full subagent) — this script only covers Tier A
#   installed       boolean — CLI binary found on PATH (or cloud-only marker)
#   binary          resolved binary name or null
#   authed          "yes" | "no" | "unknown" — based on env vars / credential files;
#                   NEVER reads or prints credential values
#   auth_evidence   list of non-secret signals that informed `authed`
#   quota_status    "unknown" (no official probe implemented yet) — orchestrator
#                   may fill this from /usage, GetUsageLimits, etc. and persist it
#   cooldown_active boolean — state file has cooldown_until in the future or
#                   status "unavailable" without an expired cooldown
#   state           raw backend_health entry from the state file, or null
#
# The script is read-only: it never mutates the state file, never calls quota
# APIs, and never prints secrets. The orchestrator merges this snapshot into
# .orchestrator-state.json's backend_health section after acting on it.
#
# Requirements: bash, jq. Individual backend probes degrade gracefully — a
# missing binary or unreadable config dir yields installed=false/authed=unknown,
# never an error exit.

set -u

STATE_FILE=${1:-.orchestrator-state.json}

if ! command -v jq &> /dev/null; then
    echo "Error: jq is not installed. Please install it first." >&2
    exit 1
fi

PROBED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
NOW_EPOCH=$(date -u +%s)

have_cmd() { command -v "$1" &> /dev/null; }

path_exists() { [ -e "$1" ] || [ -L "$1" ]; }

# Emit one backend object as a JSON string on stdout.
# Args: name tier installed binary authed auth_evidence_json state_json
emit_backend() {
    local name=$1 tier=$2 installed=$3 binary=$4 authed=$5 evidence=$6 state_json=$7
    local cooldown_active=false

    if [ "$state_json" != "null" ]; then
        local status cooldown_until
        status=$(echo "$state_json" | jq -r '.status // "unknown"')
        cooldown_until=$(echo "$state_json" | jq -r '.cooldown_until // empty')
        if [ "$status" = "unavailable" ] || [ -n "$cooldown_until" ]; then
            if [ -n "$cooldown_until" ]; then
                local cu_epoch
                cu_epoch=$(date -u -d "$cooldown_until" +%s 2>/dev/null || echo 0)
                if [ "$cu_epoch" -gt "$NOW_EPOCH" ]; then
                    cooldown_active=true
                fi
            else
                # unavailable with no recorded cooldown expiry: treat as cooling down
                cooldown_active=true
            fi
        fi
    fi

    jq -nc \
        --arg name "$name" \
        --arg tier "$tier" \
        --argjson installed "$installed" \
        --arg binary "$binary" \
        --arg authed "$authed" \
        --argjson evidence "$evidence" \
        --argjson state "$state_json" \
        --argjson cooldown_active "$cooldown_active" \
        '{
            tier: $tier,
            installed: $installed,
            binary: (if $binary == "" then null else $binary end),
            authed: $authed,
            auth_evidence: $evidence,
            quota_status: "unknown",
            cooldown_active: $cooldown_active,
            state: $state
        }' | jq -c --arg n "$name" '{($n): .}'
}

# --- Devin (baseline platform; auth managed by Devin CLI login) ---
devin_bin=""
if have_cmd devin; then devin_bin="devin"; fi
devin_installed=false; [ -n "$devin_bin" ] && devin_installed=true
devin_state=null
if [ -f "$STATE_FILE" ]; then devin_state=$(jq -c '.backend_health.devin // null' "$STATE_FILE" 2>/dev/null || echo null); fi
DEVIN=$(emit_backend "devin" "A" "$devin_installed" "$devin_bin" "unknown" '["devin CLI manages its own auth; presence of binary is the only local signal"]' "$devin_state")

# --- Cursor Agent CLI ---
cursor_bin=""
if have_cmd agent; then cursor_bin="agent"
elif have_cmd cursor-agent; then cursor_bin="cursor-agent"; fi
cursor_installed=false; [ -n "$cursor_bin" ] && cursor_installed=true
cursor_authed="no"; cursor_evidence='[]'
if [ -n "${CURSOR_API_KEY:-}" ]; then
    cursor_authed="yes"; cursor_evidence='["CURSOR_API_KEY env var set"]'
elif path_exists "$HOME/.cursor/auth.json" || path_exists "$HOME/.config/cursor/auth.json"; then
    cursor_authed="yes"; cursor_evidence='["cursor auth.json present"]'
elif [ "$cursor_installed" = "true" ]; then
    cursor_authed="unknown"; cursor_evidence='["binary installed but no env var or auth.json found — may be logged in via keychain/other store"]'
fi
cursor_state=null
if [ -f "$STATE_FILE" ]; then cursor_state=$(jq -c '.backend_health.cursor // null' "$STATE_FILE" 2>/dev/null || echo null); fi
CURSOR=$(emit_backend "cursor" "A" "$cursor_installed" "$cursor_bin" "$cursor_authed" "$cursor_evidence" "$cursor_state")

# --- Kiro CLI ---
kiro_bin=""
# Only kiro-cli counts: bare `kiro` is the Kiro IDE launcher, not the agent
# CLI — treating it as installed produces false-positive dispatches.
if have_cmd kiro-cli; then kiro_bin="kiro-cli"; fi
kiro_installed=false; [ -n "$kiro_bin" ] && kiro_installed=true
kiro_authed="no"; kiro_evidence='[]'
if [ -n "${KIRO_API_KEY:-}" ]; then
    kiro_authed="yes"; kiro_evidence='["KIRO_API_KEY env var set"]'
elif path_exists "$HOME/.local/share/kiro-cli" || path_exists "$HOME/.config/kiro-cli" || path_exists "$HOME/.kiro"; then
    kiro_authed="yes"; kiro_evidence='["kiro-cli data directory present (stored login likely)"]'
elif [ "$kiro_installed" = "true" ]; then
    kiro_authed="unknown"; kiro_evidence='["binary installed but no env var or data dir found"]'
fi
kiro_state=null
if [ -f "$STATE_FILE" ]; then kiro_state=$(jq -c '.backend_health.kiro // null' "$STATE_FILE" 2>/dev/null || echo null); fi
KIRO=$(emit_backend "kiro" "A" "$kiro_installed" "$kiro_bin" "$kiro_authed" "$kiro_evidence" "$kiro_state")

# --- Antigravity CLI (agy) ---
agy_bin=""
if have_cmd agy; then agy_bin="agy"; fi
agy_installed=false; [ -n "$agy_bin" ] && agy_installed=true
agy_authed="no"; agy_evidence='[]'
if path_exists "$HOME/.antigravity" || path_exists "$HOME/.config/antigravity"; then
    agy_authed="yes"; agy_evidence='["antigravity config/credential dir present"]'
elif [ "$agy_installed" = "true" ]; then
    agy_authed="unknown"; agy_evidence='["binary installed; credentials cached by interactive agy login — run agy once to check"]'
fi
agy_state=null
if [ -f "$STATE_FILE" ]; then agy_state=$(jq -c '.backend_health.agy // null' "$STATE_FILE" 2>/dev/null || echo null); fi
AGY=$(emit_backend "agy" "A" "$agy_installed" "$agy_bin" "$agy_authed" "$agy_evidence" "$agy_state")

# --- GitHub Copilot CLI ---
copilot_bin=""
if have_cmd copilot; then copilot_bin="copilot"; fi
copilot_installed=false; [ -n "$copilot_bin" ] && copilot_installed=true
copilot_authed="no"; copilot_evidence='[]'
if path_exists "$HOME/.copilot" || path_exists "$HOME/.config/copilot"; then
    copilot_authed="yes"; copilot_evidence='["copilot config/credential dir present"]'
elif [ "$copilot_installed" = "true" ]; then
    copilot_authed="unknown"; copilot_evidence='["binary installed; auth state managed by copilot login — run copilot once to check"]'
fi
copilot_state=null
if [ -f "$STATE_FILE" ]; then copilot_state=$(jq -c '.backend_health.copilot // null' "$STATE_FILE" 2>/dev/null || echo null); fi
COPILOT=$(emit_backend "copilot" "A" "$copilot_installed" "$copilot_bin" "$copilot_authed" "$copilot_evidence" "$copilot_state")

# --- Jules (cloud async; no local binary — presence of API key or config only) ---
jules_authed="no"; jules_evidence='[]'
if [ -n "${JULES_API_KEY:-}" ]; then
    jules_authed="yes"; jules_evidence='["JULES_API_KEY env var set"]'
elif path_exists "$HOME/.config/jules"; then
    jules_authed="yes"; jules_evidence='["jules config dir present"]'
fi
jules_state=null
if [ -f "$STATE_FILE" ]; then jules_state=$(jq -c '.backend_health.jules // null' "$STATE_FILE" 2>/dev/null || echo null); fi
JULES=$(emit_backend "jules" "A" "false" "" "$jules_authed" "$jules_evidence" "$jules_state")

# --- Merge and emit ---
jq -nc \
    --arg probed_at "$PROBED_AT" \
    --argjson devin "$DEVIN" \
    --argjson cursor "$CURSOR" \
    --argjson kiro "$KIRO" \
    --argjson agy "$AGY" \
    --argjson copilot "$COPILOT" \
    --argjson jules "$JULES" \
    '{probed_at: $probed_at, backends: ($devin + $cursor + $kiro + $agy + $copilot + $jules)}'
