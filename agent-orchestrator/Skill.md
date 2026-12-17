---
name: agent-orchestrator
description: Prescribe how orchestrator agents should manage tasks and delegate work to local subagents and/or cloud agents using GitHub repos, issues, branches, worktrees, and pull requests with Slack integration for 2-way communication. Subagents run asynchronously in the background by default. Orchestrators manage resources (disk space, RAM, cloud credits), optimize for cost over speed (free Devin models by default), and handle task dependencies and production impact.
---

## Overview

This skill defines the standard process for orchestrator agents to manage software development work through GitHub-centric workflows. Orchestrators coordinate work by:

- Using GitHub issues to define tasks
- Creating GitHub branches or local worktrees (or cloud agents) to isolate work
- Running subagents asynchronously in the background by default
- Raising pull requests for human review before merging
- Polling open pull requests for merge conflicts and CI/deployment failures and fixing or escalating them via a dedicated subagent
- Reviewing every newly opened pull request with a dedicated review subagent (description reasoning check + serious-issues-only code review, comments only - never approve or merge)
- Using Slack for 2-way communication (status updates and clarifying questions)
- Managing resource constraints (disk space, RAM, cloud credits)
- Optimizing for cost over speed (free Devin models by default)
- Respecting task dependencies and production impact windows

---

## Core Principles

### 1. GitHub-Centric Workflow

All work flows through GitHub as the single source of truth:

- **Issues** = Tasks/requirements with clear acceptance criteria
- **Branches/Worktrees** = Isolated work environments
- **Pull Requests** = Human review gates before merge
- **Commits** = Atomic, reviewed changes with clear messages

### 2. Async Background Work

Subagents run asynchronously in the background by default:
- **Orchestrator stays available**: The orchestrator can respond to new instructions while subagents work
- **Parallel execution**: Multiple subagents can run simultaneously without blocking each other
- **Notifications**: Subagents report back when complete; orchestrator can check status anytime
- **Long tasks allowed**: Subagents can take as long as needed to complete their work

### 3. Slack Integration

Slack is the bidirectional communication channel:
- **Orchestrator → Human**: Status updates (work started, completed, blocked)
- **Human → Subagent**: Answers to clarifying scope/design/architectural questions
- **Subagent → Human**: Questions during work, surfaced via Slack for human response

### 4. Resource Mindfulness

Orchestrators run on consumer-grade hardware and must respect constraints:

- **Disk space**: Monitor and prevent worktree bloat
- **RAM memory**: Limit concurrent local subagents to avoid exhaustion
- **Cloud credits**: Prioritize free models; only use paid models for high-value or high-priority tasks
- **Timeouts**: Set reasonable timeouts only to detect hung threads; subagents can take as long as needed to complete their work

### 5. Permission Management

Orchestrators must ensure subagents have the permissions they need to complete their work:

- **Approved commands**: Pre-approve common commands (git operations, package managers, build tools) in the subagent prompt
- **Permission escalation**: If a subagent encounters a permission error, orchestrator should:
  - Identify the command that failed
  - Inform the human about the unapproved command via Slack
  - The human will decide whether to approve it and update the approved command list
- **Scope control**: Subagents should only have access to commands needed for their specific task
- **Security boundary**: Never approve destructive commands (rm -rf, DROP TABLE, etc.) without explicit human confirmation
- **Human authority**: Orchestrators must NEVER modify the approved command list directly; only the human can add/remove approved commands
- **Unattended pre-approval**: Background subagents and `devin -p` cycles cannot answer permission prompts — unapproved tools are auto-denied. The approved-commands list in prompt text is not sufficient on its own; also encode it in config: `permissions.allow` / `permissions.deny` / `permissions.ask` in `.devin/config.json` (committed, shared with the team) or `.devin/config.local.json` (local override), using rule patterns like `Exec(gh)`, `Exec(git)`, `Exec(node --test)` alongside `Read(**)`/`Write(**)` path rules. Keep `deny` rules for the universal blacklist above. Pair this with custom subagent profiles (`resources/agent-profiles/`) whose `allowed-tools` frontmatter scopes which tools a worker can even attempt.
- **Universal blacklist**: Inline bash, powershell, python, or cmd commands are always blacklisted. Additionally, the following risky commands are always blacklisted:
  - **Destructive system commands**: `rm -rf`, `rm -fr`, `rm -r`, `rm -f` with wildcards (e.g., `rm -rf *`, `rm -rf /`, `rm -rf ~`), `dd`, `mkfs`, `fdisk`, `parted`, any command that could cause data loss or system damage
  - **Risky git commands**: `git push --force`, `git push -f`, `git rebase`, `git branch -d`, `git branch -D`, `git reset --hard`, `git clean -fd`, `git clean -fdx`, or any command that would rewrite public history or delete branches without human approval
- **Script preference**: If system scripting is needed that cannot be achieved with simple allowlist commands, subagents must write a dedicated, reusable Linux .sh script for the task
- **Script documentation**: The existence and purpose of any reusable .sh script must be documented for future agents to reuse

### 6. Script Management

For system scripting needs that cannot be met with simple allowlist commands:

- **Create reusable scripts**: Write dedicated Linux .sh scripts for complex operations
- **Document scripts**: Include script name, purpose, and usage instructions in a central location (e.g., `scripts/README.md` or similar)
- **Share scripts**: Make scripts available to all subagents for reuse
- **Avoid inline scripting**: Never use inline bash/powershell/python/cmd commands - always create a script file instead
- **Version control**: Commit scripts to the repository so they persist and can be reviewed

### 7. Cost Optimization

Default to free operations:

- Use free Devin models unless task is high-value or high-priority
- Prefer slower, free execution over faster, paid execution
- Only escalate to paid models when explicitly justified
- **Multi-backend dispatch**: subagents are not limited to Devin — the orchestrator selects among all healthy Tier-A backends (Devin, Cursor, Kiro, Antigravity, Copilot; Jules for cloud-async issue work) based on quota headroom and cost policy. See "Multi-Backend Subagent Dispatch" below
- **Cloud agent rationing**: Default to local agents. Only use cloud agents for:
  - Urgent tasks requiring faster completion
  - Tasks that exceed local resource constraints (RAM, disk)
  - Tasks requiring specialized cloud-only capabilities
  - Cloud agents typically have more resources and complete faster, so ration them for high-value scenarios

### 8. Dependency Awareness

Orchestrators must understand and respect:

- **Task dependencies**: Order work correctly based on what blocks what
- **Production impact**: Identify tasks requiring DB migrations, env var changes, or service restarts
- **Outage windows**: Schedule production-impacting work for approved times (e.g., after business hours)

### 9. Task Tracking and Deduplication

Orchestrators must track subagent state and prevent duplicate work:

- **State tracking**: Maintain a list of active subagents, their assigned issues, and their current status
- **Deduplication**: Never create multiple subagents for the same GitHub issue
- **Status monitoring**: Check subagent status periodically to detect completion, failure, or blocking issues
- **Cleanup**: Remove completed subagents from the active list to free resources
- **Idempotency**: If a subagent fails and is retried, ensure it doesn't duplicate work already done
- **PR-maintenance deduplication**: Never run more than one PR-maintenance subagent (merge conflicts + CI/deploy failures) at a time, and never assign the same PR item to it twice while it is still active

### 10. Helper Scripts

Orchestrators should use reusable helper scripts for common operations:

- **Polling**: Use a polling script to check for new GitHub issues every minute and open PRs for merge conflicts and CI/deployment failures every 5 minutes
- **Status checks**: Use scripts to check subagent status, resource usage, and system health
- **Git operations**: Use scripts for common git workflows (branch creation, worktree management)
- **Documentation**: All helper scripts must be documented and stored in the `resources/` folder for reuse

### 11. Real-World Orchestration Patterns

Based on proven orchestration runs, follow these patterns:

#### Worktree Isolation
- **Use `.worktrees/` directory**: Create worktrees inside the repo at `.worktrees/<slug>`
- **Use `info/exclude`**: Add `.worktrees/` to `.git/info/exclude` (not `.gitignore`) to keep `git status` clean without committing the exclude rule
- **Never share main checkout**: The main checkout may be on a feature branch with uncommitted work; always isolate agents in worktrees
- **Pre-flight environment**: Verify `origin/main`, `package-lock.json`, and exclude rules before spawning agents

#### Worktree Reuse for Multi-PR Issues
- **Reuse one worktree**: For issues requiring multiple PRs, reuse the same worktree
- **Switch branches**: Use `git checkout -b <branch> origin/main` between PRs to keep `node_modules` warm
- **Save install time**: This avoids repeated `npm ci`/`yarn install` runs

#### Concurrency and Resource Management
- **Scale isolation to disk, not compute**: When disk gets tight, shrink per-workspace footprint before reducing agent count
- **Cap by disk, not compute**: Each worktree needs its own `node_modules` (hundreds of MB)
- **Shrink footprint first**: Before reducing concurrency, apply dependency-sharing strategies:
  - **Shared install cache**: Use `npm ci --prefer-offline`, `yarn install --prefer-offline`, or `pnpm install --prefer-offline` so installs reuse the global/package-manager cache instead of downloading again
  - **Symlinked `node_modules`**: Point a worktree's `node_modules` at a canonical install (e.g., `ln -s ../canonical/node_modules node_modules`) when the dependency tree is identical, or use pnpm's content-addressable store (`pnpm install` shares packages across projects by default via hard links)
  - **Lockfile-driven reuse**: Prefer package managers that deduplicate on disk (pnpm store, npm cache) over duplicating full `node_modules` trees per worktree
- **Safe default**: 2 concurrent agents is proven safe on consumer hardware
- **Optimize installs**: Use `npm ci --prefer-offline` (or the equivalent flag for yarn/pnpm) to share the package-manager cache
- **Monitor disk**: Check available disk space before spawning new agents

#### Authentication Pattern
- **Solve auth once**: Verify authentication works before spawning agents
- **Embed recipe, not secret**: Include the exact auth command in prompts, never the token itself
- **GitHub CLI alternative**: If `gh` CLI is not installed or lacks scopes, use REST API via `~/.git-credentials`
- **Test auth**: Verify auth works with a test API call before spawning agents

#### Failure-State Propagation
- **Learn from early agents**: If an early agent discovers broken state (e.g., lint errors on main), propagate this to later prompts
- **Update prompts**: Add "only lint changed files" or similar constraints to subsequent agent prompts
- **Document caveats**: Record known-broken verification steps in the state file for future reference

#### File-Tool Staleness
- **Verify after checkout**: File read/edit tools can hold stale buffers across `git checkout`
- **Use git status**: After switching branches in a worktree, verify with `git status` or `git show`
- **Prefer shell edits**: At branch-switch boundaries, prefer shell-based edits over file tools

#### Prompt Discipline for Stateless Subagents
- **Embed full context**: Include the complete issue body, constraints, and known state in every prompt
- **Constrain open-ended issues**: Bound scope explicitly ("one small PR", "N sequential branches")
- **Flag shared files**: Warn about files that other in-flight PRs also touch; instruct agents to keep diffs minimal
- **Require uniform report**: Every agent must report: branch name, PR URL, files changed, verification results
- **Include auth recipe**: Embed the exact commands needed for git push and PR creation

#### Long-Running Orchestrator

The orchestrator is a **stateless reconcile-and-act cycle**, not a persistent thread. Every agent session starts blank; the state file (`.orchestrator-state.json`) plus the append-only event log (`.orchestrator-events.log`) are the orchestrator's memory. Each wake-up must:

1. Load the state file and event log
2. Reconcile against live GitHub state (issues, PRs, `git worktree list`) — treat state entries as possibly stale
3. Act on everything pending (triage, dispatch, review, PR-health, merge cleanup)
4. Update the state file and event log on every action, then exit

Two ways to drive cycles:

- **Event-driven wake-up (recommended)**: `resources/long-running-orchestrator.sh` stays a dumb bash poller — it diffs issues, PR health, and unreviewed PRs every interval and, only when a delta exists, invokes a one-shot `devin -p` cycle (see below). Idle time costs $0 and the poller can run under systemd/cron so it survives reboots and session death.
- **Persistent interactive thread**: an agent session that polls on an interval and acts inline. Simpler to set up but dies with the session — a dead poller means silent detection-without-action until someone notices.

Either way: **auto-spawn agents** when work appears, **follow AGENTS.md**, and **stay responsive** — never block a cycle waiting on subagents; background subagents report back asynchronously.

##### Event-Driven Wake-Up Pattern

Detection and action are decoupled: the poll script detects, a fresh agent cycle acts.

```
long-running-orchestrator.sh (bash, free)
   │ every interval: gh issue list → diff vs snapshot
   │ every PR interval: check-pr-health.sh + check-unreviewed-prs.sh
   │
   ├─ no delta → sleep, repeat. Cost: $0
   │
   └─ delta found (new/changed/closed issue, PR-health item, unreviewed PR)
        │
        ▼
   flock /tmp/orchestrator-<owner>-<repo>.lock   ← serialize cycles
   devin -p --prompt-file <rendered cycle-prompt.txt> --respect-workspace-trust false
        │
        ▼
   Fresh stateless session: read state+log → reconcile vs live GitHub
   → act (triage → worktree → subagent → state/log updates) → exit
```

- **Enable**: `ORCHESTRATOR_WAKEUP=1 ./long-running-orchestrator.sh <owner> <repo> [issue-interval] [pr-interval]`. Default is detection-only (unchanged behavior). Optional env vars: `ORCHESTRATOR_WAKEUP_LOCK` (lock path), `ORCHESTRATOR_DEVIN_BIN` (binary name), `ORCHESTRATOR_WAKEUP_TIMEOUT` (per-cycle timeout in seconds, default 1800, `0` disables — a hung `devin -p` is killed so it cannot stall the poll loop).
- **Cycle prompt**: `resources/cycle-prompt.txt` is the template; the script substitutes `{{OWNER}}`, `{{REPO}}`, `{{REPO_ROOT}}` into a temp file per invocation. Edit the template to change what a cycle does.
- **flock mutual exclusion**: overlapping cycles would double-spawn subagents. `flock -n` skips a wake-up while another cycle holds the lock; detection baselines (`.issue-snapshot.json`, `.pr-health-seen.json`, `.unreviewed-prs-seen.json`) are only committed after a wake is consumed, so the skipped deltas re-fire on a later poll instead of being lost.
- **Edge-triggered wake reasons**: all triggers fire only on *change* — issue deltas diff against the snapshot, and PR-health/unreviewed-PR item sets are fingerprinted into `.pr-health-seen.json` / `.unreviewed-prs-seen.json`. A persistent condition (failing check awaiting a human, unreviewed draft PR) wakes once, not every `PR_INTERVAL`.
- **State file is the memory**: `.orchestrator-state.json` + `.orchestrator-events.log` give the stateless cycle everything it needs. The script stamps `last_wakeup_invoked` on every cycle start and `last_successful_cycle` when `devin -p` exits 0 — **if the poller is alive but `last_successful_cycle` stops advancing, cycles are failing** (dead auth, crash, permission stall). That gap is the detection-vs-action failure signal; alert on it.
- **Prerequisite — pre-approved permissions**: `devin -p` cannot answer permission prompts; unapproved tools auto-deny. Before enabling wake-up, configure `permissions.allow`/`deny`/`ask` in `.devin/config.json` (or `.devin/config.local.json`) and install custom subagent profiles (below) so workers run on pinned cheap models with scoped tools.
- **Custom subagent profiles**: copy `resources/agent-profiles/worker.md` and `reviewer.md` into `.devin/agents/` (project) or `~/.config/devin/agents/` (global) in the target repo. They pin `model:` (cheap tier — `subagent_general` otherwise inherits the parent's premium model) and scope `allowed-tools`. The built-in `subagent_explore` has no `exec`, so it cannot run `gh pr view/diff/comment`; the `reviewer` profile exists for exactly that.

---

## Orchestrator Workflow

### Phase 1: Discover and Prioritize Tasks

1. **Fetch GitHub issues** for the target repository (use `resources/poll-issues.sh` for polling)
2. **Filter issues** by:
   - Open state
   - Labels (if applicable: priority, type, component)
   - Assignee (if any)
3. **Check for duplicates**: Verify that no active subagent is already working on the issue
4. **Triage** each issue before scheduling it (see Triage Classification below):
   - **Code-actionable**: An agent can make progress with only repo access and approved commands — proceed to prioritization
   - **Human-blocked**: Requires something only a human can provide (credentials, dashboard/external-service access, an architectural/business/product decision, an ordering constraint on other work, or production-impact approval) — do NOT spawn a subagent; follow the blocked-issue handling below
   - Before classifying, check whether a covering convention or upstream contract settles any decision the issue embeds; if so, classify code-actionable and note the authority in the dispatch prompt (see Decision-Classification Rubric below)
5. **Handle human-blocked issues**:
   - Post a triage comment on the issue stating the dependency and what unblocks it (use the template in `resources/github-templates.md`)
   - Record the blocked classification and reason in the state file's `human_blocked` section (see `resources/state-file-example.json`)
   - Notify via Slack using the "Issue Triaged as Blocked" template
   - Exclude the issue from this cycle's queue
6. **Prioritize** the remaining code-actionable issues using:
   - Dependencies (what blocks what)
   - Production impact (require outage window?)
   - Priority labels
   - Resource requirements
7. **Group** into independent batches that can run in parallel

**Output**: A prioritized task queue with dependency graph and deduplication check, plus a list of human-blocked issues with triage comments posted

### Triage Classification

Before any issue is scheduled, classify it as **code-actionable** or **human-blocked**. An issue is human-blocked when progress requires a human-only input that no agent can supply:

| Blocking Category | Examples |
|-------------------|----------|
| Credentials/secrets | API keys, tokens, SSH access, cloud account credentials |
| External access | Dashboard or SaaS admin access, production consoles, third-party accounts |
| Business decision | Product direction, pricing, scope trade-offs only the human can make |
| Ordering constraint | Must wait for another issue/PR to merge or a specific sequence of work |
| Production approval | Outage window sign-off, manual prod verification, rollback authority |

For human-blocked issues:

1. **Post a triage comment** on the GitHub issue explaining the blocking dependency and the concrete action that unblocks it (template in `resources/github-templates.md`)
2. **Record it in the state file** under `human_blocked` with: issue number, blocking category/reason, what unblocks it, triage timestamp, and last re-check timestamp
3. **Notify via Slack** so the human knows action is needed
4. **Do not burn agent resources**: never spawn a subagent for a human-blocked issue

**Re-check behavior**: On each polling cycle, re-evaluate `human_blocked` issues when blocking conditions may have changed — e.g., a human replies on the issue or via Slack, a prerequisite issue/PR is merged or closed, or credentials/access are confirmed available. When the block clears, remove the entry from `human_blocked` and return the issue to the normal Phase 1 queue.

### Decision-Classification Rubric

The skill must distinguish **settled** decisions from **open** ones — not just "agent vs human". Apply this rubric at triage *and* mid-work whenever a subagent hits a choice it can technically execute but should not decide unilaterally.

| Class | Definition | Handling |
|-------|------------|----------|
| **Convention-covered** | The decision is already settled by an explicit project convention: `.conventions/` state, AGENTS.md rules, an existing ADR, a lint/CI-enforced rule, or a `code-conventions-aligner` catalog entry | Proceed; cite the convention in the PR body. Never block. |
| **Upstream-settled** | The decision is settled by a relevant upstream contract (OpenRewrite recipe, Eclipse Transformer, vendor API spec) per the `upstream-reference` skill's alignment report | Proceed per the contract; record the upstream + version consulted in the PR body |
| **Human decision required** | Architectural, licensing, product-direction, security/auth-posture, public-API, or repo-structure decisions with multiple defensible answers and no covering convention/contract | Block or escalate — never let the subagent choose |

**Pre-flight check (before triage):** For each target repo, check for `.conventions/` (the `code-conventions-aligner` operational mode), AGENTS.md decision rules (e.g., "architectural decisions require human approval"), and any `upstream-reference` alignment report that already exists for the repo. Load these before classifying issues so convention-covered and upstream-settled decisions are recognized as such.

**Triage step:** Before classifying an issue, determine whether a covering convention or upstream contract settles the decision it embeds. An issue can describe concrete work (delete a submodule, renumber ADRs) while silently embedding an open decision (should it exist? which numbers?). If the decision is settled, classify **code-actionable** and note the authority (convention or upstream + version) in the dispatch prompt so the subagent cites it in the PR body.

**High-stakes indicators** (non-exhaustive — any of these with no covering authority means human decision required): changes to licensing/module boundaries, feature flags, ADRs or decision records, deleting/moving repo structure, submodules, gitlinks, or directories, authN/authZ/session/security-model changes, public API/schema/data-contract changes, dependency-policy changes (adding/removing major deps), and issue text that hedges ("wire it or remove it", "needs a decision", "decide whether").

**Trivial exemption (critical):** naming, formatting, comment/doc wording, test organization, internal refactors with no behavior change, and choosing between equivalent implementations must NOT escalate — if every ambiguous call escalated, the skill would be unusable. When unsure whether a decision is settled, escalate: "if unsure, plan the decision with the human" (the `code-conventions-aligner` AI Autonomy catalog).

**Never block on:** trivial/cosmetic decisions; convention-covered decisions (proceed and cite the authority); upstream-settled decisions (implement the contract and record upstream/version in the PR body). **Block/ask only on:** genuinely open high-stakes decisions with multiple defensible answers and no covering authority.

### Mid-Work Escalations and Pending Decisions

Subagents must escalate decisions they can technically execute but should not decide (see the Decision Boundaries section in `resources/subagent-prompt-template.md`). The orchestrator handles escalations as follows:

1. **Record immediately**: Add an entry to `pending_human_decisions` in the state file on every escalation (schema in `resources/state-file-example.json`); update-on-every-event semantics apply.
2. **Post a "decision needed" comment** on the linked issue or PR (template in `resources/github-templates.md`) and notify via Slack.
3. **Keep the subagent blocked, not dead**: Leave it in `active_subagents` with `status: "blocked"` and `blocked_on: "<decision-id>"`; never respawn a subagent for the same issue while it waits (dedup rules apply).
4. **Re-check on each poll**: Look for human replies on the linked issue/PR/Slack thread. When answered, record `human_answer`/`answered_at`, relay the answer to the waiting subagent, and mark the entry `applied` via `applied_via`. If the subagent already finished, mark the entry `obsolete` instead.
5. **Escalation types**: `issue-triage` (decision surfaced during Phase 1), `subagent-escalation` (decision surfaced mid-work), `pr-comment` (decision surfaced on an open PR, e.g., a "decision needed" review comment or deferred call like a techdebt note).

### Phase 2: Allocate Resources

For each task or batch:

1. **Assess resource needs**:
   - Estimated disk space for worktree
   - RAM for subagent(s)
   - Cloud model requirement (free vs paid)
2. **Check available resources**:
   - Disk space on host
   - Available RAM
   - Cloud credit balance
3. **Decide execution strategy** (default to local agents):
   - **Local subagent**: Default choice for most tasks if resources allow
   - **Cloud agent**: Only for urgent tasks, resource-constrained scenarios, or when local agents are unavailable
   - **Sequential processing**: If resources would be exhausted by parallel execution
4. **Limit concurrency**: Set a safe maximum (e.g., 2-3 local subagents max) based on hardware
5. **Select the subagent backend** (see "Multi-Backend Subagent Dispatch"): probe backend health, pick the healthiest/quota-richest Tier-A platform per the configured preference order, and record the choice in the state file
6. **Prepare approved commands**:
   - Identify common commands needed for this task type (git, npm/yarn/pnpm, build tools, test runners)
   - Create an approved commands list for the subagent
   - Include in the subagent prompt
   - The approved commands list is managed by the human; orchestrator does not modify it

**Output**: Execution plan with resource allocation per task

### Phase 3: Delegate to Subagents

For each task:

1. **Check for existing subagent**: Verify no active subagent is already working on this issue
2. **Create work environment**:
   - Create a new branch from main: `git checkout -b feature/issue-123-description`
   - OR create a worktree: `git worktree add ../repo-issue-123 feature/issue-123-description`
   - OR spin up a cloud agent with the branch checked out
3. **Prepare approved commands**:
   - Identify common commands needed for this task type (git, npm/yarn/pnpm, build tools, test runners)
   - Create an approved commands list for the subagent
   - Include in the subagent prompt
   - The approved commands list is managed by the human; orchestrator does not modify it
4. **Launch subagent** with a refined prompt (see Subagent Prompt Template below). For non-Devin backends, launch via `resources/run-external-subagent.sh --backend <cursor|kiro|agy|copilot> --worktree <path> --prompt-file <file>`; for Devin, use `run_subagent` with the appropriate profile. Record the backend in `active_subagents`
5. **Track subagent state**: Add to active subagent list with issue number, branch name, backend, and start time
6. **Notify via Slack**: "Started work on issue #123: [title]"
7. **Monitor execution**:
   - If subagent asks clarifying questions, surface to human via Slack
   - If human answers via Slack, relay to subagent
   - Track progress and detect blocking issues
   - Check subagent status periodically (use `resources/check-subagent-status.sh`)
8. **Comment on issue at PR open**: When the subagent reports its pull request is open, post a status comment on the GitHub issue with the PR link and current status (use the PR-open template in `resources/slack-templates.md`)

**Output**: Subagent running in isolated environment, with communication bridge to human and state tracking

### Phase 4: Review and Merge

When subagent completes work:

1. **Inspect results**:
   - Review code changes in the branch/worktree
   - Run tests (if test infrastructure exists)
   - Check for production impact (migrations, env vars, etc.)
2. **Create pull request** with:
   - Clear title referencing the issue
   - Description linking to the issue
   - Summary of changes
   - Production impact notes (if any)
3. **Notify via Slack**: "Ready for review: PR #456 for issue #123"
4. **Wait for human approval**:
   - Human reviews PR in GitHub
   - Human approves or requests changes
   - If changes requested, loop back to subagent with feedback
5. **Merge** after approval:
   - Merge PR via GitHub UI or command
   - Verify zero unpushed commits on the branch (`git log origin/<branch>..<branch>` is empty)
   - Post a closing summary comment on the GitHub issue (use the merge template in `resources/slack-templates.md`; include branch, files changed, verification results, and deviations from the uniform report)
   - Delete branch/worktree after merge
   - **Sync the primary checkout** so running dev servers pick up the merged code:
     - Run `agent-orchestrator/resources/sync-main-checkout.sh` from the primary checkout (or `git fetch` + `git pull --ff-only --autostash` manually)
     - The sync uses autostash so uncommitted work survives, and refuses non-fast-forward updates
     - Verify the resulting HEAD matches upstream (`git rev-parse HEAD` vs `git rev-parse @{u}`)
     - Edge cases abort safely: detached HEAD, diverged local commits, or missing upstream — escalate to the human rather than forcing
   - Notify via Slack: "Merged PR #456 for issue #123; primary checkout synced to <sha>"
6. **Cleanup**: Remove subagent from active list to free resources

**Output**: Code merged to main, environment cleaned up, subagent removed from active list

### Phase 5: Handle Production Impact

For tasks with production impact:

1. **Identify impact type**:
   - DB migration
   - Env var change
   - Service restart
   - Breaking API change
2. **Determine outage requirement**:
   - Is zero-downtime possible?
   - If not, what's the expected downtime?
   - What's the blast radius (affected users, features)?
3. **Schedule approval**:
   - Ask human for approval time window
   - Confirm the window is outside business hours (if required)
   - Get explicit human confirmation before proceeding
4. **Execute in window**:
   - Wait until approved time
   - Execute change
   - Verify success
   - Notify via Slack: "Production change complete: [description]"

**Output**: Production change executed safely within approved window

### Phase 6: Maintain PR Health (Merge Conflicts and CI/Deploy Failures)

Orchestrators must keep open pull requests healthy and mergeable. PR health is polled less frequently than issues (every 5 minutes by default) using `resources/check-pr-health.sh`, which detects three categories of problems:

- **Merge conflicts**: `mergeable: CONFLICTING` or `mergeStateStatus: DIRTY` (treat `UNKNOWN` as "GitHub is still computing" and re-check next poll)
- **Failing checks/CI**: status check rollup entries with failing conclusions (build, test, lint, deploy-preview jobs, etc.); in-progress/pending checks are ignored
- **Failed deployments**: GitHub deployments whose latest status is `failure` or `error`, matched back to PRs by head branch or head SHA where possible

Workflow:

1. **Poll for issues**: Run `resources/check-pr-health.sh` every 5 minutes and collect all detected items.
2. **Deduplicate**: Skip items already assigned to the PR-maintenance subagent, items a human is actively resolving, and drafts if the repository policy excludes them. Never spawn more than one PR-maintenance subagent at a time.
3. **Spawn a single subagent** when one or more items are found. The subagent processes items **sequentially, one PR at a time** (multiple items on the same PR are grouped), using the template in `resources/pr-maintenance-prompt-template.md`.
4. **Resolution policy**:
   - Fix automatically **only when the correct resolution/fix is obvious/unambiguous** (e.g., non-overlapping conflict hunks, generated files or lockfiles that can be regenerated, lint/type errors with a clear fix, transient deploy failures that can be retried)
   - If the correct fix is **not clear**, do NOT guess: leave the branch untouched, record the diagnosis (conflicted files, check logs, deployment logs), and ask the human for clarification or manual resolution via Slack
   - For merge conflicts, prefer merging the base branch into the PR branch (`git merge origin/main`) over rebasing; never force-push or rewrite PR history
   - The subagent may push fix commits to PR branches, but must verify (build/test/lint) before pushing; if verification fails and the cause is unclear, treat it as ambiguous and escalate
5. **Push and report**: Push fixes with a regular `git push` (no force) and report per-item results: resolved, escalated, failed, or skipped.
6. **Notify via Slack**: Announce when PR health issues are detected and the subagent starts; report each item outcome; escalate ambiguous items immediately rather than batching them silently.

**Output**: PR health issues either fixed with verified commits or escalated to the human with enough context (diagnosis + logs) to decide

### Phase 7: Review New PRs (Dedicated Review Subagent)

Every newly opened pull request gets a dedicated review subagent. This is separate from Phase 6 PR health: the review agent checks description quality and serious code issues, and it must NEVER approve, merge, close, or modify the PR - review and comments only.

Workflow:

1. **Detect**: On the PR-health cadence (every 5 minutes by default), run `resources/check-unreviewed-prs.sh <owner> <repo> [state-file]`. It lists open PRs whose numbers are not in the state file's `reviewed_prs` array. PRs opened while the orchestrator was down appear here automatically (backfill path).
2. **Deduplicate**: Skip PRs already recorded in `reviewed_prs`, PRs currently assigned to an active PR-review subagent (see `pr_review_agent` in the state file), and drafts if repository policy excludes them.
3. **Spawn review subagent(s)** using the template in `resources/pr-review-prompt-template.md`. The subagent (a) checks the PR body for a reasoning section (why this approach, trade-offs, risks, follow-ups) and comments if missing or inadequate, and (b) performs a serious-issues-only code review (logic, security, stability - explicitly not style), posting one comment per finding.
4. **Track in state file**: When a review completes, append the PR to `reviewed_prs` (`pr_number`, `reviewed_at`, `result`) so restarts don't cause duplicate reviews.
5. **Notify via Slack**: Announce when the review subagent is spawned ("PR review started for PR #<n>") and again when it finishes ("PR review complete for PR #<n>: <summary of comments posted>").

**Output**: Every open PR has either been reviewed (recorded in `reviewed_prs`) or is queued/active for review; description gaps and serious issues surfaced as PR comments

---

## Multi-Backend Subagent Dispatch

Subagent work is not limited to Devin. The orchestrator maintains a catalog of **Tier-A backends** — full subagents that receive the same prompt template and Decision Boundaries as Devin subagents and may handle decision-bearing work — and selects among them per dispatch based on health and quota.

### Tier-A backend catalog

| Backend | Invocation | Setup notes |
|---------|-----------|-------------|
| `devin` | `run_subagent` profiles / `devin -p` | baseline; see `resources/agent-profiles/` |
| `cursor` | `agent -p` headless via `run-external-subagent.sh` | Cursor subscription quota; no official quota probe |
| `kiro` | `kiro-cli chat --no-interactive` via wrapper | free tier or `KIRO_API_KEY` (paid plans) |
| `agy` | `agy -p` headless via wrapper | Antigravity free weekly quota; Google's Gemini CLI successor |
| `copilot` | `copilot -p` headless via wrapper | Copilot Free monthly AI credits or paid plan |
| `jules` | Jules Tools CLI / REST API / `jules` issue label | **cloud-async only** — opens its own PRs; dispatch at issue level, never inside a worktree |

Full install/auth/headless/quota notes per backend: `resources/external-agent-configs.md`.

### Dispatch policy

Provider selection runs in two phases so spawn-time cost stays near zero:

1. **Init-time planning (once per orchestrator start / wake-up cycle)**: run `resources/provider-mix.sh plan`. It probes all Tier-A backends once via `backend-health.sh`, computes a selection weight per eligible backend (quota headroom when known, equal shares otherwise), and stores the ratio in the state file's `provider_mix` section. Never probe per-dispatch.
2. **Spawn-time pick (per delegation, state-only)**: run `resources/provider-mix.sh pick`. It reads `provider_mix` + `backend_health` cooldowns (no probing), selects a backend by deficit-round-robin over the stored weights so the ratio is honored across a window of picks rather than per-roll, records the pick in `provider_mix.recent_picks`, and emits JSON. `backend:null` (`mode:"fallback"`/`"stale"`/`"none-eligible"`) means `provider_mix` is missing, stale (>24h), or every weighted backend entered cooldown since planning — fall back to the health gate below.
3. **Health gate (fallback path)**: never dispatch to a backend with `cooldown_active: true` or `status: "unavailable"` in `backend_health`.
4. **Preference order (fallback path)**: among healthy backends, follow the configured order (e.g., `subagent_backend_order` in repo/agent config). Suggested default: `devin` → `agy` → `kiro` → `copilot` → `cursor` (paid quota last). The human tunes this to their actual subscriptions.
5. **Fallback chain**: on backend failure, `run-external-subagent.sh` classifies the error and applies a cooldown; the orchestrator retries the dispatch on the next pick (re-run `pick` — it re-checks cooldowns — or the next backend in preference order on the fallback path). Never retry a backend in cooldown — the fallback chain always terminates at "notify human via Slack", not "retry forever".

`provider_mix` covers all Tier-A backends including `devin` — `pick` may return `devin`, in which case dispatch via `run_subagent` profiles / `devin -p` instead of `run-external-subagent.sh` (which only wraps `cursor`, `kiro`, `agy`, `copilot`). Because the `devin` CLI binary is not required for `run_subagent`-based dispatch, `plan` skips devin's installed/authed probe gates and honors only cooldown/unavailable state. `jules` remains issue-level cloud-async dispatch, outside the ratio.

### Backend health registry (circuit breaker)

`backend_health` in the state file is the orchestrator's memory of which backends work right now. `run-external-subagent.sh` maintains it automatically; `backend-health.sh` produces read-only live probes the orchestrator merges in.

Per-backend fields: `status` (`healthy`/`degraded`/`unavailable`/`unknown`), `quota_remaining_pct`, `quota_reset_at`, `consecutive_failures`, `cooldown_until`, `last_success_at`, `last_failure_at`, `last_error` (`{class, snippet}`), `probed_at`.

Failure classes and cooldowns:

| Class | Meaning | Response |
|-------|---------|----------|
| `auth` | missing/expired credentials | 24h cooldown, `unavailable`, escalate to human via Slack |
| `quota_exceeded` | rate limit / quota / 402/429 | exponential backoff 15m→6h cap; record `quota_reset_at` when known |
| `transient` | timeout / other non-zero exit | exponential backoff 15m→1h cap |
| `task_failure` | backend ran fine, task failed | do NOT penalize backend health; fall to next backend or re-scope |

Rules: 3 consecutive failures → `unavailable`; a single `auth` or `quota_exceeded` → immediate cooldown. After `cooldown_until` passes the next dispatch is a probe — success resets to `healthy`, failure re-applies backoff. Quota exhaustion is expected and temporary; never treat it as a broken backend.

### External backend invocation

Use `resources/run-external-subagent.sh` for `cursor`, `kiro`, `agy`, and `copilot`:

```bash
./run-external-subagent.sh --backend <name> --worktree <path> \
    --prompt-file <rendered-prompt> [--model <m>] [--timeout <s>]
```

- Re-checks `backend_health` cooldowns before launching (exit 3 = do not dispatch; also exit 3 on `daily_budget_exceeded`/`concurrency_limit`/`state_lock_timeout` when `.dispatch_policy.<backend>` is set in the state file — checks, the in-flight `.in_flight_dispatches` reservation, and the dispatch audit event all run under the state flock so concurrent invocations cannot race past the caps)
- Runs the CLI's headless mode inside the worktree with unattended-write flags appropriate to that backend (`--force --sandbox` for Cursor, `--trust-all-tools` for Kiro, etc.)
- Emits a JSON summary on stdout: `exit_code`, `failure_class`, `output_file`, `stderr_file`, `duration_s`, updated `health` entry, `health_updated` (false when the completion-time state lock timed out and the health merge was skipped — fail closed, audit events still recorded), plus `sandbox`, `env_scrub`, `prompt_sha256`, `suspicious_output`
- Writes the agent's raw output to `--output` (default `<worktree>/.subagent-<backend>-<epoch>.out`; must resolve inside the worktree) and stderr to `<output>.stderr`
- Scrubs the child environment to an allowlist (`env -i`; `--env-scrub off`/`SUBAGENT_ENV_PASSTHROUGH` to adjust), supports `--sandbox bwrap|firejail|auto` OS isolation (bwrap binds system dirs + worktree + HOME rw, tmpfs `/tmp`, plus SSH agent socket, user runtime dir, PATH dirs, `/nix`/`/snap`, and the backend binary's real dir — best-effort; deps outside those can still fail), `--kill-after` on timeout, `--dry-run` planning, `flock`-serialized `backend_health` updates (fail closed on lock timeout), serialized `.dispatch_policy` budgets that count in-flight dispatches, and per-dispatch audit events — security model and per-backend deny configs in `resources/threat-model.md` and `resources/backend-permissions/`
- Updates `backend_health.<backend>` in the state file on every run

The prompt file is the rendered `subagent-prompt-template.md` — external backends get identical scope constraints, approved commands, auth recipe, decision boundaries, and failure conditions as Devin subagents. Git/PR auth inside the worktree uses the same `~/.git-credentials` recipe (credential-exposure trade-off documented in the template); each backend's own vendor auth is separate and documented in `external-agent-configs.md`.

---

## State Management

### State File Schema

Maintain a single persistent state file (e.g., `.orchestrator-state.json`) so a new or restarted session can reconstruct full orchestration context without relying on chat memory. See `resources/state-file-example.json` for the format. The state file is the source of truth; the example file documents every supported section:

- **`active_subagents`**: Running issue subagents — issue number, branch, worktree path, `backend` (`devin`/`cursor`/`kiro`/`agy`/`copilot`/`jules`), start time, status (`running`/`blocked`), last check, `blocked_on` (pending-decision id) when awaiting a human decision
- **`backend_health`**: Per-backend dispatch health — status, quota snapshot, consecutive failures, cooldown_until, last success/failure, last error class. Maintained by `run-external-subagent.sh` and `backend-health.sh`; see "Multi-Backend Subagent Dispatch"
- **`provider_mix`**: Init-time provider selection ratio — `computed_at`, `weights` (per eligible external backend, sum ~1), `eligible`, `recent_picks`. Written by `provider-mix.sh plan`, consumed by `provider-mix.sh pick`; stale (>24h) or missing entries trigger the health-gate fallback
- **`pending_human_decisions`**: Open and recently resolved human-decision escalations — id, type (`issue-triage`/`subagent-escalation`/`pr-comment`), issue/PR numbers, the decision, options, recommendation, raised_by/at, status (`awaiting-human`/`answered`/`applied`/`obsolete`), human_answer/answered_at/applied_via
- **`pr_maintenance_agent`**: The single PR-maintenance subagent — assigned items, blocked items, status, last check
- **`open_issues`**: Snapshot of open issues from the last issue poll — number, title, labels, status (`open`/`dispatched`/`deferred`/`blocked`), assigned-subagent flag, dependency blockers
- **`in_flight_prs`**: Open PRs under orchestration — PR/issue numbers, branch, worktree path, URL, status (`open`/`checks-failing`/`conflict`/`needs-review`), head SHA, last check
- **`merge_cleanup_actions`**: Merge→cleanup action map — for each recently merged PR, the pending actions (`delete-branch`, `remove-worktree`, `remove-from-state`) and their status
- **`resolved_items`**: Recently resolved work (merged PRs, closed issues, fixed PR-health items) with resolution type, timestamp, and notes — retained briefly for auditability, then pruned
- **`worktree_inventory`**: All known worktrees — path, branch, linked issue, purpose (`subagent`/`pr-maintenance`/`post-merge-cleanup`), last-seen timestamp
- **`disk_headroom`**: Latest disk check — available GB, warn-below threshold, timestamp
- **`human_blocked`**: Items blocked on human action — type, PR/issue number, reason, detail, since-timestamp, escalation channel
- **`last_poll` / `last_pr_health_poll` / `last_unreviewed_prs_poll`**: Timestamps of the last issue, PR-health, and unreviewed-PR polls
- **`last_wakeup_invoked` / `last_successful_cycle`**: Written by `long-running-orchestrator.sh` wake-up mode — stamped when a `devin -p` cycle is invoked and when it exits 0. If `last_wakeup_invoked` advances but `last_successful_cycle` does not, cycles are failing silently; treat as an `error`-level event

### Update-on-Every-Event Semantics

- Update the state file **immediately on every orchestration event**: issue discovered, subagent spawned/completed/failed, PR opened/updated/merged, cleanup action queued or completed, worktree created/removed, disk check run, item escalated to human
- Never batch state changes across events; a crash between events must not lose context
- On session start, **load the state file first** and reconcile it against live GitHub state (open issues, open PRs, `git worktree list`) before spawning anything new
- On restart, treat `active_subagents`/`in_flight_prs` entries as possibly stale: verify status via `resources/check-subagent-status.sh` and PR health before acting
- Prune `resolved_items` once cleanup actions complete; keep `human_blocked` until the human resolves the item

### Deduplication Rules

- Before creating a new subagent, check the active subagent list
- If an issue number already exists in the active list, skip creating a new subagent
- If a subagent fails and is retried, reuse the same branch/worktree
- Clean up completed subagents from the active list immediately after merge
- If a PR number already appears in the state file's `reviewed_prs` array, do not spawn another PR-review subagent for it

### Polling Strategy

- Poll GitHub issues every 60 seconds using `resources/poll-issues.sh`
- Poll open PRs for merge conflicts and CI/deployment failures every 5 minutes using `resources/check-pr-health.sh` (less frequent than issue polling)
- Poll for unreviewed open PRs every 5 minutes using `resources/check-unreviewed-prs.sh` and spawn review subagents per `resources/pr-review-prompt-template.md`
- **Event-driven wake-up**: with `ORCHESTRATOR_WAKEUP=1`, `resources/long-running-orchestrator.sh` invokes a flock-serialized `devin -p` cycle (prompt from `resources/cycle-prompt.txt`) whenever any of the above detects a delta — the poller itself stays free bash; see "Event-Driven Wake-Up Pattern" above
- Check subagent status every 60 seconds using `resources/check-subagent-status.sh`
- Use `resources/cleanup-worktrees.sh` to clean up old worktrees periodically

### Event Log

Maintain an append-only event log to answer "what happened while I wasn't looking" and to debug the orchestrator itself. Slack notifications are ephemeral and the state file only holds current state; the event log is the history.

- **Location**: `.orchestrator-events.log` in the working repository root (one JSON object per line, JSON Lines format)
- **Format**: `{"timestamp":"<ISO8601 UTC>","type":"<type>","message":"<description>","details":{<context>}}`
- **Append-only**: never rewrite, truncate, reorder, or rotate the log; it is a plain text file that grows over time
- **Logging**: use `resources/log-event.sh <type> <message> [details-json]` to append entries; override the location with the `ORCHESTRATOR_EVENTS_LOG` env var

Event types:

| Type | When to log |
|------|-------------|
| `detection` | New issue/PR/comment detected by polling; new PR health problem (conflict, failing check, failed deployment) detected |
| `action` | Subagent spawned, PR raised, merge performed, worktree/branch cleanup, escalation to human, production change executed |
| `error` | Poll failures, script errors, subagent failures, permission denials, ambiguous items needing human decision |

Every detection and action the orchestrator performs should produce a log entry with enough detail (issue/PR numbers, branch names, outcomes) to reconstruct what happened without Slack or the state file.

---

## Subagent Prompt Template

When delegating to a subagent, use the template in `resources/subagent-prompt-template.md`. Replace all `<placeholder>` values with actual content.

---

## Slack Communication Patterns

Use the templates in `resources/slack-templates.md` for all Slack notifications and GitHub issue lifecycle comments (PR-open status and merge closing summary).

---

## Example Orchestrator Session

See `resources/example-session.md` for a complete example of an orchestrator session.

---

## Resource Management Rules

### Disk Space

- Before creating worktrees, check available disk space: `df -h`
- Clean up old worktrees regularly: `git worktree prune`
- Prefer branch switching over worktrees if disk space is tight
- **Shrink per-workspace footprint before reducing agent count**: shared install cache, symlinked `node_modules` to a canonical install, or `--prefer-offline` variants per package manager (see Concurrency and Resource Management above)
- Monitor worktree size during subagent execution
- Delete worktrees immediately after merge, but **only after verifying zero unpushed commits** on the worktree's branch (`git log origin/<branch>..<branch>`); never delete a worktree or branch whose work has not been confirmed merged or pushed

### RAM Memory

- Limit concurrent local subagents to 2-3 on consumer hardware
- Monitor RAM usage: `free -h` or equivalent
- If RAM is tight, prefer sequential execution over parallel
- Consider cloud agents for memory-intensive tasks

### Cloud Credits

- Default to free Devin models
- Only use paid models for:
  - High-value tasks (critical path, high business impact)
  - High-priority tasks (urgent, deadline-driven)
  - Tasks requiring advanced capabilities not available in free tier
- Track cloud credit usage
- Alert human if credits are running low

---

## Dependency Management

### Task Dependencies

Before starting work, build a dependency graph:

```
Task A (no deps) → Task B (depends on A) → Task C (depends on B)
               ↘ Task D (depends on A) → Task E (depends on D)
```

- Start with independent tasks (no dependencies)
- Only start dependent tasks after their dependencies are merged
- Use GitHub issue linking to document dependencies
- If dependency is blocked, notify human via Slack

### Production Impact Classification

Classify each task as:

| Impact Type | Description | Requires Outage Window? |
|-------------|-------------|------------------------|
| None | Code-only change, no DB, no config | No |
| Low | Config change with feature flag, backward-compatible DB migration | Maybe (if rollback risk) |
| Medium | Breaking DB migration, env var change, service restart | Yes |
| High | Major schema change, breaking API change, data migration | Yes, extensive planning |

For Medium/High impact tasks:

- Get explicit human approval for outage window
- Schedule outside business hours (if applicable)
- Prepare rollback plan
- Notify stakeholders via Slack before and after

---

## Error Handling and Recovery

### Subagent Failure

If a subagent fails (per the failure conditions in the prompt template):

0. **External backend failures**: when the failure came from a `run-external-subagent.sh` dispatch, the wrapper has already classified it (`auth`/`quota_exceeded`/`transient`) and applied a `backend_health` cooldown — do NOT retry that backend until `cooldown_until`; dispatch the same work to the next healthy backend in preference order instead. `auth` failures additionally need a human to fix credentials (Slack alert).

1. **Capture error logs**
2. **Diagnose the failure**:
   - Resource exhaustion (disk, RAM)?
   - Dependency missing?
   - Permission error?
   - Bug in subagent prompt?
   - Dev environment broken (cannot compile/build/commit)?
   - Task scope too large (needs re-scoping)?
   - Infinite loop or hung thread?
   - Attempted to use inline scripting (should have created a script file)?
   - Attempted to use destructive system command (rm -rf, dd, mkfs, etc.)?
   - Attempted to use risky git command (force push, rebase, branch deletion, etc.)?
3. **Retry strategy**:
   - If resource issue: reduce concurrency, free resources, retry
   - If dependency issue: install dependency, retry
   - If permission error: ask orchestrator to inform human about the unapproved command, wait for human approval and manual update to the approved list, then retry
   - If bug in prompt: refine prompt, retry
   - If dev environment broken: notify human for manual intervention
   - If task scope too large: notify human for re-scoping
   - If infinite loop: kill subagent and refine prompt with clearer constraints
   - If inline scripting attempted: instruct subagent to create a dedicated .sh script file instead
   - If destructive system command attempted: instruct subagent to stop immediately and ask for human approval
   - If risky git command attempted: instruct subagent to stop and ask for human approval before proceeding
4. **Notify human** via Slack if failure cannot be auto-recovered

### PR Rejection

If human rejects a PR:

1. **Capture feedback** from PR comments
2. **Relay to subagent** with the feedback
3. **Subagent iterates** on the work
4. **Raise new PR** or update existing PR
5. **Loop** until approved

### Ambiguous PR Health Issues

If the PR-maintenance subagent reports an issue it cannot fix unambiguously (merge conflict, failing check, or failed deployment):

1. **Do not retry blindly**: Do not re-dispatch the same item to the subagent until the human responds
2. **Escalate via Slack**: Send the diagnosis (PR number, conflicted files or failing check/deployment logs, and the subagent's analysis) using the "PR Issue Needs Human Decision" template
3. **Wait for human**: The human either fixes manually, provides guidance, or approves a suggested fix
4. **Relay guidance**: Pass the human's answer back to the subagent (or a new PR-maintenance subagent) to continue
5. **Resume polling**: Other PR health items may still be processed; only the ambiguous item is paused

### Production Rollback

If production change fails:

1. **Execute rollback plan** immediately
2. **Notify human** via Slack with failure details
3. **Investigate root cause**
4. **Fix issue** in separate branch
5. **Schedule retry** with human approval

---

## Output Checklist

When orchestrator completes a session:

- [ ] All open issues have been processed (or deferred with reason)
- [ ] Each issue has a corresponding branch/worktree
- [ ] Each issue has a subagent working on it (or completed)
- [ ] Pull requests are raised for completed work
- [ ] Open PRs were checked for merge conflicts and CI/deployment failures (every 5 minutes)
- [ ] Every open PR was reviewed by a dedicated review subagent and recorded in `reviewed_prs`
- [ ] Human has been notified via Slack at key milestones
- [ ] Production impact tasks have outage window approval
- [ ] Resources (disk, RAM, credits) were not exhausted
- [ ] Worktrees are cleaned up after merge
- [ ] Dependency graph was respected
- [ ] Free models were used by default
- [ ] Subagent dispatch respected `backend_health` cooldowns and the configured backend preference order

---

## When to Use

- You need to coordinate multiple GitHub issues across a repository
- You want to scale development work through parallel subagents
- You need to ensure human review before code merges
- You want to track work status via Slack
- You're running on resource-constrained hardware
- You need to optimize for cost over speed
- You want agents to escalate architectural/high-stakes decisions (licensing, ADRs, repo structure, auth/security, public contracts) to humans instead of deciding unilaterally — see Decision-Classification Rubric

---

## When Not to Use

- Single task that doesn't require orchestration
- Repository without GitHub integration
- No Slack integration available
- Human wants direct control over every commit
- Task requires real-time human-in-the-loop iteration (subagent overhead too high)

---

## Variations

### Minimal Orchestrator

For simple repositories with low complexity:

- Skip dependency graph (assume all independent)
- Skip resource checks (assume sufficient)
- Skip Slack integration (use GitHub comments only)
- Use only local subagents, no cloud agents

### High-Priority Orchestrator

For urgent, deadline-driven work:

- Use paid models by default for speed
- Increase concurrency (within resource limits)
- Use cloud agents for parallelism
- Aggressive Slack notifications
- Human-in-the-loop at every milestone

### Production-First Orchestrator

For production-critical repositories:

- Strict outage window enforcement
- Manual approval for all production-impacting changes
- Rollback plans required for all Medium/High impact tasks
- Extensive pre-merge testing
- Human review for every PR, no auto-merge
