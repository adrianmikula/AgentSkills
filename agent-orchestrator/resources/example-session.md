# Example Orchestrator Session

This is an example of how an orchestrator agent might respond to a user request.

## User Prompt

```
I want you to act as an orchestrator agent. Iterate through the list of GitHub issues for this repo, and create a subagent for each issue. Each subagent should raise a new PR which fixes the issue.
```

## Orchestrator Response

```
I'll act as an orchestrator agent. Let me start by fetching the GitHub issues for this repository.

[Fetching issues...]

Found 5 open issues:
1. #42: Fix login bug on mobile devices (Priority: High, No dependencies)
2. #43: Add user profile page (Priority: Medium, Depends on #42)
3. #44: Migrate user sessions to new DB schema (Priority: High, Production impact: Medium)
4. #45: Update API rate limits (Priority: Low, No dependencies)
5. #46: Add dark mode (Priority: Low, No dependencies)

Building dependency graph:
- #42 (no deps) → #43 (depends on #42)
- #44 (no deps, but requires outage window)
- #45 (no deps)
- #46 (no deps)

Resource check:
- Disk space: 50GB available
- RAM: 8GB available
- Cloud credits: Sufficient

Execution plan:
Batch 1 (parallel, 3 subagents max):
- #42: Fix login bug (local subagent)
- #44: Migrate sessions (local subagent, will ask for outage window approval)
- #45: Update rate limits (local subagent)

Batch 2 (after #42 merges):
- #43: Add user profile (local subagent)

Batch 3 (anytime):
- #46: Add dark mode (local subagent, free model)

Starting Batch 1...
[Creating branches/worktrees for #42, #44, #45]
[Launching 3 subagents]
[Notifying via Slack]

Monitoring progress...
```

## Decision-Classification Examples

These examples show the Decision-Classification Rubric (see `../Skill.md`) applied in practice. The goal is to distinguish **settled** decisions (convention-covered, upstream-settled, or trivial) from **open** high-stakes ones — only the open ones escalate.

### Example 1: Issue correctly classified human-blocked at triage

Issue: "Decide what to do with orphaned `premium-mcp-server` — wire it or remove it."

```
[Pre-flight: checked AGENTS.md — it states "architectural decisions require
human approval"; no .conventions/ state and no upstream-reference alignment
report cover this module.]

Triage: applying the rubric to issue #44.
- The issue hedges ("wire it or remove it") and touches repo structure
  (module boundaries) — a high-stakes indicator.
- No convention or upstream contract settles whether the module should exist.
- Classification: human-blocked (business/architectural decision).

Actions:
- Posted "Decision needed" comment on issue #44 (template in
  github-templates.md) listing options: wire into community tier / remove /
  defer, with a recommendation.
- Recorded pending_human_decisions entry dec-...-001 (type: issue-triage,
  status: awaiting-human).
- Notified via Slack. No subagent spawned.
```

### Example 2: Mid-work subagent escalation

Issue #46 asks to fix docs drift, including orphaned `AgentRules/` gitlink, ADR numbering 0065–67, and a deferred auth decision. The subagent starts work, then hits a choice it can technically execute but must not decide unilaterally.

```
[Subagent on issue #46 reaches the AgentRules/ gitlink. Deleting it is just
`git rm` — technically executable, not a permission error — but removing a
submodule/restructuring repo layout is on the Decision Boundaries list.]

Subagent escalates via the orchestrator:
- decision: "delete the AgentRules/ gitlink or restore it as a real submodule?"
- options: [delete gitlink, restore submodule, defer]
- recommendation: "delete — it has no .gitmodules entry and no consumers"

Orchestrator:
- Recorded pending_human_decisions entry dec-...-003 (type:
  subagent-escalation, raised_by: subagent:issue-46).
- Posted "Decision needed" comment on issue #46 and notified via Slack.
- Kept the subagent in active_subagents with status "blocked",
  blocked_on "dec-...-003". No respawn.
- [Human answers "delete it" via Slack → orchestrator relays to subagent,
  marks entry applied via the subagent. Subagent continues with the docs
  fixes.]
```

Note what did NOT escalate: renumbering ADRs 0065–67 → 0007–09 was checked
against the repo's ADR convention — an existing ADR sequence already settled
the numbering scheme, so that was convention-covered and the subagent
proceeded (citing the ADR convention in the PR body). Only the gitlink
deletion and the auth-posture deferral required human input.

### Example 3: Decision correctly NOT escalated (convention-covered)

Issue: "Rename `parseConfig` to something clearer."

```
[Subagent identifies two candidate names. This is a naming choice — on the
trivial exemption list — and the repo's AGENTS.md naming rules (or the
code-conventions-aligner catalog) already prescribe the convention.]

Subagent proceeds with the convention-compliant name, cites the convention
in the PR body, and does not escalate. No pending_human_decisions entry.
```

Similarly, when an `upstream-reference` alignment report exists for the repo
(e.g., an OpenRewrite recipe fixing an invariant), the orchestrator classifies
the issue code-actionable, notes the upstream + version in the dispatch prompt,
and the subagent records it in the PR body — no human round-trip needed.
