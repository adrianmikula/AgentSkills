# GitHub Templates

Use these templates for orchestrator-to-human communication on GitHub issues and PRs.

## Triage Comment (Blocked Issue)

Post this comment on an issue classified as human-blocked during Phase 1 triage. State the dependency and the concrete action that unblocks it.

```
⛔ **Triage: blocked — needs human action**

**Classification:** human-blocked (requires human input; no agent will be spawned)
**Blocking dependency:** <blocking category — credentials / external access / business decision / ordering constraint / production approval>
**What unblocks it:** <concrete action the human must take>
**Next step:** Once unblocked, this issue will be re-triaged and picked up by an agent automatically.

_Automated triage by the agent-orchestrator. Reply on this issue or via Slack to unblock._
```

## Decision Needed (Pending Human Decision)

Post this comment whenever a decision requires human input — whether surfaced at triage or mid-work by a subagent. Record the decision in the state file's `pending_human_decisions` section (schema in `state-file-example.json`) before or immediately after posting.

```
❓ **Decision needed — agent-orchestrator**

**Decision:** <the decision that must be made>
**Context:** <issue/PR number and why this decision surfaced>
**Options identified:** <list the defensible options>
**Recommendation:** <recommendation with rationale, or "none">
**What happens next:** Once answered, the agent will <concrete next action>. Reply on this issue/PR or via Slack.

_Automated escalation by the agent-orchestrator (pending decision `<id>`)._
```
