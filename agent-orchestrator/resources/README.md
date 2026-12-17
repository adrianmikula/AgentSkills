# Agent Orchestrator Helper Scripts and Resources

This folder contains reusable helper scripts, templates, and examples for the agent-orchestrator skill.

## Scripts

### poll-issues.sh
Poll GitHub issues for a repository on an interval and report deltas (new / changed / closed) against a persisted baseline snapshot. Prints a `[heartbeat]` line every cycle.

**Usage:**
```bash
./poll-issues.sh <owner> <repo> [state] [interval-seconds]
```

**Example:**
```bash
./poll-issues.sh adrianmikula AgentSkills open 60
```

**Delta tracking:**
- The first run establishes a baseline snapshot in `.poll-issues-state.json` (override with `POLL_STATE_FILE`) and reports no deltas.
- Each later poll diffs the live API response against the snapshot and prints `delta:` lines for new issues, updated issues (`updatedAt` changed: new comments, labels, edits), and closed/disappeared issues.
- Failed API calls or non-JSON responses are logged as warnings and skipped; they never overwrite the snapshot, so outages or machine sleep cannot be mistaken for "no issues".

**Requirements:**
- GitHub CLI (`gh`) installed and authenticated (`gh auth login` or `GH_TOKEN` env var)
- `jq` installed

### check-pr-health.sh
Check open pull requests for health issues: merge conflicts, failing checks/CI, and failed deployments. Poll on a slower cadence than issues (every 5 minutes by default).

**Usage:**
```bash
./check-pr-health.sh <owner> <repo>
```

**Example:**
```bash
./check-pr-health.sh adrianmikula AgentSkills
```

**Output:** JSON object with three arrays: `conflicts`, `failing_checks`, `failed_deployments` (all empty when healthy).

**Requirements:**
- GitHub CLI (`gh`) installed and authenticated
- `jq` installed

**Notes:**
- `mergeable=UNKNOWN` is treated as "still computing", not a conflict
- In-progress/pending checks are not reported as failures
- Failed deployments are matched back to open PRs by head branch or head SHA where possible

### check-unreviewed-prs.sh
List open pull requests that have not yet been reviewed by the PR-review subagent (description reasoning check + serious-issues-only code review). Read-only; never posts comments or mutates state. If the state file is missing or has no `reviewed_prs` key, ALL open PRs are reported - this is the backfill path for PRs opened while the orchestrator was down.

**Usage:**
```bash
./check-unreviewed-prs.sh <owner> <repo> [state-file]
```

**Example:**
```bash
./check-unreviewed-prs.sh adrianmikula AgentSkills .orchestrator-state.json
```

**Output:** JSON object with one array: `unreviewed_prs` (empty when every open PR has been reviewed). A PR counts as reviewed when its number appears in the state file's `reviewed_prs` array.

**Requirements:**
- GitHub CLI (`gh`) installed and authenticated
- `jq` installed

### check-subagent-status.sh
Check the status of active subagents and detect stale ones.

**Usage:**
```bash
./check-subagent-status.sh [state-file]
```

**Example:**
```bash
./check-subagent-status.sh .orchestrator-state.json
```

**Requirements:**
- `jq` installed
- State file exists (default: `.orchestrator-state.json`)

### cleanup-worktrees.sh
Clean up old git worktrees to free disk space. Before removing an old worktree it verifies that the worktree's checked-out branch has zero unpushed commits (`git log origin/<branch>..<branch>`); worktrees with unpushed work, no upstream, or detached HEAD are kept (fail-safe). Branches are left intact for the human/orchestrator to delete after merge.

**Usage:**
```bash
./cleanup-worktrees.sh [repo-path] [days-old]
```

**Example:**
```bash
./cleanup-worktrees.sh /path/to/repo 7
```

**Requirements:**
- Run from within a git repository or specify the repo path

### log-event.sh
Append a timestamped event to the append-only orchestrator event log (JSON Lines).

**Usage:**
```bash
./log-event.sh <type> <message> [details-json]
```

**Example:**
```bash
./log-event.sh detection "new issue detected" '{"issue": 42, "title": "Add feature"}'
./log-event.sh action "subagent spawned" '{"issue": 42, "branch": "feature/issue-42"}'
./log-event.sh error "poll-issues.sh failed" '{"exit_code": 1}'
```

**Event types:** `detection` (new issue/PR/comment, PR health problem), `action` (spawn, merge, cleanup, escalate, production change), `error` (poll failures, script/subagent failures, escalations).

**Event log format:** one JSON object per line — `{"timestamp":"<ISO8601 UTC>","type":"<type>","message":"<description>","details":{...}}` — appended to `.orchestrator-events.log` in the working directory. The log is append-only: never rewrite or truncate it.

**Requirements:**
- `jq` installed

**Notes:**
- Override the log file location with the `ORCHESTRATOR_EVENTS_LOG` environment variable
- See the "Event Log" section in `Skill.md` for the full convention

### long-running-orchestrator.sh
Long-running orchestrator that polls for new GitHub issues and PR health issues (merge conflicts, failing checks, failed deployments) at configurable intervals. Also polls for unreviewed PRs on the PR-health cadence (Phase 7).

**Usage:**
```bash
./long-running-orchestrator.sh <owner> <repo> [issue-interval-seconds] [pr-interval-seconds]
```

**Example:**
```bash
./long-running-orchestrator.sh adrianmikula AgentSkills 60 300
```

**Event-driven wake-up (opt-in):**
Set `ORCHESTRATOR_WAKEUP=1` to decouple detection from action: whenever a delta is detected (issue new/changed/closed, PR-health item, or unreviewed PR), the script invokes a one-shot `devin -p` orchestrator cycle — a fresh stateless session that reads `.orchestrator-state.json` + `.orchestrator-events.log`, reconciles against live GitHub, acts, and exits. Idle polls cost $0.

```bash
ORCHESTRATOR_WAKEUP=1 ./long-running-orchestrator.sh adrianmikula AgentSkills 60 300
```

- Cycles are serialized with `flock` (default lock `/tmp/orchestrator-<owner>-<repo>.lock`, override with `ORCHESTRATOR_WAKEUP_LOCK`); a wake-up arriving while a cycle runs is skipped, and detection baselines are held so the same deltas re-fire on the next poll rather than being lost.
- All wake triggers are edge-triggered: issue deltas diff against `.issue-snapshot.json`, while PR-health and unreviewed-PR items are fingerprinted into `.pr-health-seen.json` / `.unreviewed-prs-seen.json` and only wake when the detected set *changes*. A persistent condition (failing check awaiting a human, unreviewed draft PR) fires one cycle, not one every `PR_INTERVAL`.
- The prompt comes from `cycle-prompt.txt` with `{{OWNER}}`, `{{REPO}}`, `{{REPO_ROOT}}` substituted per invocation. `devin -p` runs with `--respect-workspace-trust false` (required — `-p` cannot show the trust prompt).
- The devin binary defaults to `devin`; override with `ORCHESTRATOR_DEVIN_BIN`.
- Each cycle runs under `timeout` (default 1800s, override with `ORCHESTRATOR_WAKEUP_TIMEOUT`; `0` disables) so a hung `devin -p` cannot stall the poll loop — a timeout kills the cycle, releases the lock, and is logged as an error event.
- The script stamps `last_wakeup_invoked` in the state file on each cycle start and `last_successful_cycle` when the cycle exits 0. If invoked timestamps advance but successful ones do not, cycles are failing — the poller-alive-but-nothing-acts failure mode.
- Cycle start/finish/failure is appended to the event log via `log-event.sh`.
- **Prerequisite**: `devin -p` cannot answer permission prompts — pre-approve commands via `permissions.allow`/`deny`/`ask` in `.devin/config.json` (or `.devin/config.local.json`) and install the custom subagent profiles in `agent-profiles/` before enabling. See the "Event-Driven Wake-Up Pattern" section in `../Skill.md`.
- Default (`ORCHESTRATOR_WAKEUP` unset or `0`) is detection-only: deltas are printed to stdout exactly as before.

**Requirements:**
- GitHub CLI (`gh`) installed and authenticated (`gh auth login` or `GH_TOKEN` env var)
- `jq` installed
- `flock` and `devin` CLI only required when `ORCHESTRATOR_WAKEUP=1`
- State files will be created: `.orchestrator-state.json`, `.processed-issues.txt`, `.issue-snapshot.json`, `.pr-health.json`, `.unreviewed-prs.json`, plus `.pr-health-seen.json` / `.unreviewed-prs-seen.json` wake fingerprints when wake-up is enabled

**Features:**
- Polls for issue deltas at configurable intervals (default: 5 minutes), diffing the live issue set against `.issue-snapshot.json` rather than an ever-growing processed list
- Re-baselines the issue snapshot from the live API on startup, so restarts, network outages, or machine sleep cannot silently skip or misreport deltas
- Reports new, changed (updatedAt differs: re-triage on new comments/labels), and closed issues each cycle
- Failed issue or PR-health API calls are logged and skipped; they never overwrite the snapshot or `.pr-health.json`, so errors are never indistinguishable from "no issues"
- Prints a `[heartbeat]` line every poll cycle for transparency
- Polls PR health (conflicts, failing checks, failed deployments) on a separate interval (default: 5 minutes)
- Polls for unreviewed open PRs on the same PR-health interval via `check-unreviewed-prs.sh`, writing `.unreviewed-prs.json` and stamping `last_unreviewed_prs_poll` in the state file
- Wake triggers are all edge-triggered: PR-health and unreviewed-PR wake reasons fire only when the detected item set changes vs `.pr-health-seen.json` / `.unreviewed-prs-seen.json`, so persistent conditions do not re-fire cycles
- Tracks processed issues to avoid duplicate subagent spawns
- Maintains state file for active subagents and the PR-maintenance agent
- Graceful shutdown on Ctrl+C

### backend-health.sh
Probe Tier-A subagent backends (devin, cursor, kiro, agy, copilot, jules) for binary presence, auth signals, and cooldown state, and emit a JSON snapshot. Read-only: never mutates state, never reads credential values, never calls quota APIs.

**Usage:**
```bash
./backend-health.sh [state-file]
```

**Example:**
```bash
./backend-health.sh .orchestrator-state.json | jq '.backends.kiro'
```

**Output:** `{"probed_at": ..., "backends": {"<name>": {tier, installed, binary, authed, auth_evidence, quota_status, cooldown_active, state}}}`. `authed` is `yes`/`no`/`unknown`; `cooldown_active` is computed from the state file's `backend_health` entries (`cooldown_until` in the future or `status: "unavailable"`).

**Requirements:**
- `jq` installed
- Individual backend probes degrade gracefully — missing binaries yield `installed: false`, never an error exit

### provider-mix.sh
Compute and apply the Tier-A provider selection ratio. Splits provider selection into a heavy init-time step and a light spawn-time step: `plan` probes all backends once (via `backend-health.sh`) and stores selection weights in the state file's `provider_mix` section; `pick` reads only the state file and chooses a backend by deficit-round-robin over the stored weights, honoring `backend_health` cooldowns that appeared since planning. Covers all Tier-A backends including `devin` (dispatched via `run_subagent`, not the wrapper); `jules` stays out (issue-level cloud-async).

**Usage:**
```bash
./provider-mix.sh plan [--state-file <path>]   # run once per orchestrator init/cycle
./provider-mix.sh pick [--state-file <path>]   # run per external dispatch
```

**Weight model:** a backend is eligible when `installed`, `authed != "no"`, not `cooldown_active`, `status != "unavailable"`, and `cooldown_until` is absent or past — except `devin`, which skips the installed/authed gates (its availability is the orchestrator harness itself, dispatched via `run_subagent`). Weight = `quota_remaining_pct/100` when a quota probe reports one (clamped to [0.05, 1.0]); unknown-quota backends share equally (or take the mean of known weights). `pick` then selects by largest deficit (`weight * window − recent count`) over the last `PROVIDER_MIX_WINDOW` picks (default 10), breaking ties by `PROVIDER_PREFERENCE_ORDER` (default `agy,kiro,copilot,cursor`).

**Output:** `plan` → `{mode:"plan", computed_at, weights, eligible}`; `pick` → `{backend, mode:"weighted"|"fallback"|"stale"|"none-eligible", ...}`. `backend:null` means fall back to the health-gate → preference-order policy. `provider_mix` older than `PROVIDER_MIX_MAX_AGE_H` hours (default 24, 0=never) is treated as stale.

**Requirements:** `jq`; `plan` also needs `backend-health.sh` alongside.

### run-external-subagent.sh
Launch a Tier-A external subagent CLI (`cursor`, `kiro`, `agy`, `copilot`) headless inside a worktree. Enforces `backend_health` cooldowns before dispatch (exit 3 = do not dispatch), runs the CLI's unattended headless mode, captures output, classifies failures (`auth`/`quota_exceeded`/`transient`/timeout), applies exponential-backoff cooldowns, and records the outcome back into `backend_health` in the state file.

Security hardening (see `threat-model.md`): the child runs with a scrubbed environment (`env -i` + allowlist; `--env-scrub off` or `SUBAGENT_ENV_PASSTHROUGH` to adjust), optional OS sandbox (`--sandbox bwrap|firejail|auto`, default `none`/`$SUBAGENT_SANDBOX`; the bwrap profile binds system dirs + worktree + HOME rw, tmpfs `/tmp`, plus the SSH agent socket, user runtime dir, PATH dirs, `/nix`/`/snap` when present, and the backend binary's real dir — best-effort, dynamic deps outside those can still fail), `--output` must resolve inside the worktree (symlinks rejected), `timeout -k` kills after `--kill-after` (default 30s), `backend_health` updates are serialized with `flock` and fail closed (a lock timeout at completion skips the health merge; the summary reports `health_updated:false`), optional `.dispatch_policy.<backend>` `{daily_budget, max_concurrent}` caps are enforced under the same flock — the check, an in-flight `.in_flight_dispatches` record (pid-checked, removed on completion), and the dispatch audit event are serialized so concurrent invocations cannot race past the caps — every dispatch/completion writes an audit event (backend, prompt SHA-256, worktree, exit class) via `log-event.sh`, and credential-shaped strings in captured output set `suspicious_output` in health + an error audit event. `--dry-run` prints the resolved plan (command argv, env var *names*, sandbox) without dispatching.

**Usage:**
```bash
./run-external-subagent.sh --backend <cursor|kiro|agy|copilot> \
    --worktree <path> --prompt-file <file> \
    [--model <model>] [--timeout <seconds>] [--kill-after <seconds>] \
    [--output <file>] [--state-file <path>] [--extra-args "<args>"] \
    [--sandbox <none|auto|bwrap|firejail>] [--env-scrub <on|off>] [--dry-run]
```

**Example:**
```bash
./run-external-subagent.sh --backend agy --worktree .worktrees/issue-46 \
    --prompt-file /tmp/prompt-46.md --timeout 1800
```

**Output:** JSON summary on stdout — `backend`, `exit_code`, `failure_class`, `output_file`, `stderr_file`, `duration_s`, `dispatched`, `health` (updated backend_health entry). Raw agent output goes to `--output` (default `<worktree>/.subagent-<backend>-<epoch>.out`), stderr to `<output>.stderr`.

**Exit codes:** `0` completed (or `--dry-run` plan emitted), `1` CLI exited non-zero (non-timeout — the CLI's original code is in the JSON `exit_code` field), `2` backend not installed, `3` backend in cooldown/unavailable/budget-limited or state lock timeout, `4` bad args / missing files / output path outside worktree, `124` timeout. Wrapper codes 2/3/4/124 never collide with the vendor CLI's exit code.

**Failure handling:** a single `auth` failure → 24h cooldown + `unavailable` (needs human credential fix); `quota_exceeded` → immediate cooldown + exponential backoff (15m→6h cap, auto-recovers after `cooldown_until`); `transient`/timeout → exponential backoff (15m→1h cap); 3 consecutive failures → `unavailable`. Success resets to `healthy`. See "Multi-Backend Subagent Dispatch" in `../Skill.md`.

**Requirements:**
- `jq`, `timeout` (coreutils), and `flock` (util-linux) installed
- The backend CLI installed and authenticated — see `external-agent-configs.md`
- Optional: `bwrap` (bubblewrap) or `firejail` for `--sandbox`; `sha256sum`/`shasum` for prompt hashing (skipped gracefully if absent)

### cycle-prompt.txt
Prompt template for the stateless orchestrator cycle invoked by `long-running-orchestrator.sh` when `ORCHESTRATOR_WAKEUP=1`. The script substitutes `{{OWNER}}`, `{{REPO}}`, and `{{REPO_ROOT}}` into a temp file and passes it to `devin -p --prompt-file`. The cycle reads the state file and event log (its memory), reconciles against live GitHub, acts on all pending work per the skill, updates state/log on every action, and exits — or exits immediately if nothing needs doing.

## Agent Profiles

Custom Devin CLI subagent profiles for orchestrated work. Copy the `.md` files into `.devin/agents/` in the target repo (project scope) or `~/.config/devin/agents/` (global scope) to activate them; the file name becomes the profile identifier passed to `run_subagent`.

### agent-profiles/worker.md
General-purpose implementation worker pinned to `model: swe-1-6-fast` (cheap tier) with `allowed-tools`: read, grep, glob, exec, edit, write. Use instead of `subagent_general`, which inherits the parent's (possibly premium) model — every general subagent costs like a full extra session on that model.

### agent-profiles/reviewer.md
Read-only PR reviewer pinned to a cheap model with `allowed-tools`: read, grep, glob, exec. The `exec` access exists for `gh pr view/diff/comment` — the built-in `subagent_explore` has no `exec` and cannot fetch PR bodies or post comments. Reviewers post comments only; they never approve, merge, or modify the PR.

**Notes:**
- `model:` is the only way to run a write-capable subagent on a model other than the parent's; adjust the pinned model to your plan's free/cheap tier.
- `allowed-tools` scopes which tools the subagent can attempt; per-command gating still comes from `permissions.allow`/`deny`/`ask` in `.devin/config.json` — required for unattended runs where prompts cannot be answered.
- Custom profiles cannot spawn subagents by default (`max-nesting` unset); add `max-nesting: N` only if deliberate nesting is needed.

### sync-main-checkout.sh
Fast-forward the primary (main) checkout to its upstream after a merge, so running dev servers pick up the newly merged code. Run this from Phase 4 of the orchestrator skill after a PR is merged.

**Usage:**
```bash
./sync-main-checkout.sh [--path <dir>] [--remote <name>] [--allow-diverged]
```

**Example:**
```bash
./sync-main-checkout.sh
```

**Defaults:**
- `--path`: primary checkout directory (defaults to the main worktree of the repository containing the current directory)
- `--remote`: remote name (defaults to the branch's configured remote, falling back to `origin`)

**Behavior:**
- Fetches the remote, reports ahead/behind counts, then runs `git pull --ff-only --autostash` so uncommitted work is stashed and restored automatically
- Verifies the resulting HEAD equals upstream before reporting success
- Aborts safely (never discards work or rewrites history) on:
  - Detached HEAD — check out a branch and re-run
  - Diverged local commits — re-run with `--allow-diverged` to merge upstream with `--no-rebase`, or resolve manually
  - Missing upstream — configure `branch.<name>.remote`/`merge` first

**Requirements:**
- Run inside (or pointed at) a git repository
- Git >= 2.6 for `--autostash` support

## Templates and Examples

### subagent-prompt-template.md
Template for creating subagent prompts with all required sections:
- Context (repository, branch, worktree, known issues)
- Task description and scope constraints
- Constraints and approved commands
- Authentication recipe
- Command restrictions
- Failure conditions
- Decision Boundaries (what the subagent may decide vs must escalate to the human)
- Expected output format

### pr-maintenance-prompt-template.md
Template for the single PR-maintenance subagent that handles merge conflicts, failing checks/CI, and failed deployments sequentially:
- Work item list grouped by PR
- Auto-fix only when obvious/unambiguous; escalate ambiguous items with diagnosis
- Git rules (merge base into branch, never rebase/force-push)
- Worktree rules, approved commands, authentication recipe
- Command restrictions and failure conditions
- Uniform per-item report format (resolved / needs-human / failed / skipped)

### pr-review-prompt-template.md
Template for the dedicated PR-review subagent spawned for each newly opened pull request:
- Task 1: checks the PR body for a reasoning section (why this approach, trade-offs, risks, follow-ups) and comments if missing or inadequate
- Task 2: serious-issues-only code review (logic, security, stability - explicitly not style), one comment per finding
- Hard rules: NEVER approve, merge, close, or modify the PR; comments only; no style nitpicks
- Approved commands (read-only gh/git plus PR-comment writes only), authentication recipe, uniform report format

### slack-templates.md
Slack notification templates for:
- Issue triaged as human-blocked
- Work started/completed/blocked/failed
- Permission requests
- Production change notifications
- PR health issues detected/resolved/needs-human-decision
- PR review started/complete
- Human-to-subagent question relay
- GitHub issue comment templates: PR-open status comment and merge closing summary (branch, files changed, verification results, deviations)

### github-templates.md
GitHub issue/PR templates for:
- Triage comment posted on human-blocked issues (blocking dependency + unblock path)
- "Decision needed" comment posted for pending human decisions (options, recommendation, unblock path)

### example-session.md
Complete example of an orchestrator session showing:
- Issue discovery and prioritization
- Dependency graph building
- Resource checking
- Execution planning
- Subagent spawning and monitoring

### threat-model.md
Security review record for external subagent dispatch (issue #29): assets at risk (git/vendor credentials, repo contents, orchestrator state, paid quota), trust boundaries (untrusted issue/PR/repo content vs. auto-approved agents), per-backend data flow and permission configs, mitigations enforced in the wrapper, residual accepted risks, and a hardening roadmap. Read this before changing dispatch flags or permission philosophy.

### backend-permissions/
Committed deny-list configurations for Tier-A external backends: `.cursor/cli.json` (repo root, auto-applies in worktrees), `kiro-permissions.yaml`, `agy-settings.json`, and `copilot-permissions.md` templates covering the universal blacklist, credential paths, and network-egress limits each vendor can express. Includes install locations and a verification checklist.

### external-agent-configs.md
Setup and configuration notes for Tier-A external subagent backends (Cursor Agent CLI, Kiro CLI, Antigravity `agy`, GitHub Copilot CLI) plus the Jules cloud-async path: install commands, auth flows (incl. headless device-code/URL flows), headless invocation flags, unattended-permission guidance, quota signals and their limits, and a supply-chain note requiring pinned versions + human-approved upgrades for closed-source vendor binaries. Also documents the `backend_health` failure classes/cooldowns and how to add a new backend.

### state-file-example.json
Example state file format for reconstructing full orchestration context on session start/restart:
- Active subagents: issue number, branch name, worktree path, start time, status, last check timestamp
- `human_blocked` items blocked on human action: issue/PR number, blocking reason, what unblocks it, triage and last re-check timestamps, escalation channel
- PR-maintenance agent items and blocked items
- PR-review agent PR numbers and the `reviewed_prs` list (prevents duplicate reviews across restarts)
- Last unreviewed-PRs-poll timestamp
- Open-issue snapshot: number, title, labels, status, assigned-subagent flag, blockers
- In-flight PRs: PR/issue numbers, branch, worktree, URL, status, head SHA, last check
- Merge→cleanup action map: pending actions (delete-branch, remove-worktree, remove-from-state) per merged PR
- Resolved items: recently merged/closed/fixed work with resolution and timestamp
- Worktree inventory: path, branch, linked issue, purpose, last-seen timestamp
- Disk headroom: available GB, warn-below threshold, last check
- Human-blocked items: type, PR/issue number, reason, detail, since, escalation channel
- `active_subagents` entries record the dispatch `backend` (devin/cursor/kiro/agy/copilot/jules)
- `backend_health`: per-backend dispatch health for Tier-A backends — status, quota snapshot, consecutive failures, cooldown_until, last success/failure/error, suspicious_output flag; maintained by `run-external-subagent.sh` (flock-serialized) and probed by `backend-health.sh`
- `dispatch_policy`: optional per-backend `{daily_budget, max_concurrent}` guardrails enforced by `run-external-subagent.sh` under the state flock (checks + in-flight reservation + audit event serialized; in-flight dispatches count toward `max_concurrent` via pid-checked `.in_flight_dispatches` records) — see `threat-model.md`
- `pending_human_decisions`: open/resolved human-decision escalations (id, type, issue/PR, decision, options, recommendation, status, answer/applied_via)
- Last poll, PR-health-poll, and unreviewed-PRs-poll timestamps
- Wake-up timestamps: `last_wakeup_invoked` (each `devin -p` cycle start) and `last_successful_cycle` (cycle exit 0) — a growing gap means cycles are failing while the poller stays alive

The file is updated on every orchestration event; see "State Management" in `../Skill.md` for semantics.

## State File Format

The orchestrator should maintain a single state file (default: `.orchestrator-state.json`) as the source of truth for all orchestration context. See `state-file-example.json` for the full schema. Update it immediately on every event (issue discovered, subagent spawned/completed, PR opened/merged, cleanup queued/done, worktree created/removed, disk check, human escalation) and reconcile it against live GitHub/worktree state on session start.

## Polling Strategy

- **GitHub issues**: Poll every 60 seconds using `poll-issues.sh` (reports new/changed/closed deltas against a persisted baseline snapshot)
- **PR health**: Poll every 5 minutes using `check-pr-health.sh` (merge conflicts, failing checks, failed deployments)
- **Unreviewed PRs**: Poll every 5 minutes using `check-unreviewed-prs.sh`; spawn PR-review subagents per `pr-review-prompt-template.md` (Phase 7 in Skill.md)
- **Subagent status**: Check every 60 seconds using `check-subagent-status.sh`
- **Worktree cleanup**: Run `cleanup-worktrees.sh` periodically (e.g., daily) to free disk space
- **Long-running orchestration**: Use `long-running-orchestrator.sh` for continuous polling (issues and PR health on separate intervals, both defaulting to 5 minutes)
- **Event-driven wake-up**: With `ORCHESTRATOR_WAKEUP=1`, the same script invokes a flock-serialized `devin -p` cycle (prompt: `cycle-prompt.txt`) on any detected delta — detection stays free bash, all agent work happens in stateless cycles. See `../Skill.md` "Event-Driven Wake-Up Pattern"

## Adding New Scripts and Resources

When adding new helper scripts or resources:

1. Make scripts executable (`chmod +x script.sh`)
2. Add documentation to this README
3. Update the main Skill.md to reference the new resource
4. Follow naming conventions:
   - Scripts: `verb-noun.sh` (e.g., `poll-issues.sh`, `check-status.sh`)
   - Templates: `*-template.md` (e.g., `subagent-prompt-template.md`)
   - Examples: `example-*.md` (e.g., `example-session.md`)
   - Data: `*-example.json` (e.g., `state-file-example.json`)
