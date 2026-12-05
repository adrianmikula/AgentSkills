# Agent Workflow

Use this resource when planning, delegating, reviewing, or maintaining a Roblox game repository with AI agents.

## Source-of-truth rules

- Requirements, acceptance criteria, and task state belong in GitHub issues or the project's chosen task system.
- The repository contains code, docs, scripts, and templates; chat history is not durable memory.
- `AGENTS.md` should be short and point to the relevant skills/resources; detailed conventions belong in `docs/` or skill resources.
- `.orchestrator-state.json` or equivalent state should track active agents, branches, PRs, and blockers when multiple agents are used.

## Recommended agent phases

### Phase A — Discovery

- Read `README.md`, `SETUP.md`, `docs/codebase/ARCHITECTURE.md`, `COMMANDS.md`, `docs/COMMON_ISSUES.md`, and package/toolchain files.
- Check git status before editing; never overwrite unrelated user work.
- Identify whether the task is code-actionable or blocked on credentials, Studio access, asset rights, or a product decision.

### Phase B — Plan

- Convert the request into a small vertical slice.
- Identify files likely touched and verification commands.
- For critical logic, identify the upstream contract before implementation.
- Surface ambiguity early; do not invent product scope.

### Phase C — Implement

- Work in an isolated branch/worktree for non-trivial changes.
- Keep diffs scoped to the issue.
- Add or update tests alongside behavior changes.
- Update docs when commands, architecture, or recurring issues change.

### Phase D — Verify

Run the project's fast checks first:

1. Compile/typecheck.
2. Unit tests.
3. Lint on touched files.
4. Targeted runtime/manual check for Roblox-visible behavior.

Do not claim completion based only on compilation if the change affects runtime lifecycle, networking, assets, or persistence.

### Phase E — Review and merge

- Open a PR with the issue link, summary, test plan, and production-impact notes.
- Review for server authority, remote validation, lifecycle cleanup, asset ownership, secrets, generated files, and docs drift.
- Human merges. Agents do not merge or push without approval.

## Worktree and branch discipline

- Use `.worktrees/<slug>` or the project's chosen isolation pattern.
- Keep the main checkout clean for human work.
- Do not share one checkout between concurrent agents.
- Reuse a worktree for sequential PRs only when dependencies are identical and the branch is switched cleanly.
- Check disk and RAM before spawning multiple local agents.

## Prompt discipline for subagents

Every delegated task should include:

- The issue/spec and acceptance criteria.
- Exact branch/worktree.
- Approved commands only.
- Files or areas likely to change.
- Verification commands and expected outputs.
- Required final report: branch, PR URL, files changed, verification results, blockers.
- Warning about shared files touched by other in-flight work.

## Documentation that pays for itself

Maintain these living docs:

- `COMMANDS.md` — what to run, expected duration, and what not to run.
- `docs/COMMON_ISSUES.md` — symptom, root cause, fix, prevention.
- `docs/codebase/ARCHITECTURE.md` — current module boundaries and data flow.
- `docs/standards/code-review-checklist.md` — project-specific review gates.
- `docs/decisions/` — architectural rationale for non-obvious choices.

When an agent resolves a recurring issue, add or update `COMMON_ISSUES.md` instead of relying on chat memory.

## Review checklist for agent-produced Roblox code

- Server validates every client request.
- Remote payloads are serializable and minimal.
- Services/controllers follow the chosen framework lifecycle.
- No yielding calls in init paths that block startup.
- RemoteSignal/event connections happen after the framework promises they depend on have resolved.
- Cleanup paths disconnect events, destroy instances, and clear timers/cooldowns.
- Errors are logged with context; no unexplained fallback paths.
- Asset IDs come from registries and have ownership/permission checks.
- Tests cover the changed pure logic or state transition.
- Generated/package directories are untouched.

## Production-impact gates

Require explicit approval before:

- Publishing a place or uploading assets.
- Changing Open Cloud scopes or API keys.
- Running destructive scripts against a place file or DataStore.
- Force-pushing, deleting branches, or rewriting shared history.
- Migrating or deleting persistent player data.
