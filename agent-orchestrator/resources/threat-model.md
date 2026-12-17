# agent-orchestrator Threat Model — External Subagent Dispatch

Scope: the multi-backend subagent dispatch path introduced for issue #27 /
PR #28 — `run-external-subagent.sh` launching vendor CLIs (`cursor`/`agent`,
`kiro-cli`, `agy`, `copilot`) headless and unattended inside git worktrees,
plus the state they share with the orchestrator (`.orchestrator-state.json`,
`.orchestrator-events.log`).

This document is the security-review record for issue #29. It describes
assets, trust boundaries, per-backend data flow, the mitigations that are
enforced in code/config, and the **residual risks the human has accepted**
("permissive for now").

## Assets

| Asset | Where it lives | Why it matters |
|---|---|---|
| GitHub credentials | `~/.git-credentials`, `GH_TOKEN`/`GITHUB_TOKEN` env, `gh` keyring/hosts.yml, SSH keys in `~/.ssh` | Push/PR as the user; repo write access |
| Vendor CLI credentials | `CURSOR_API_KEY`, `KIRO_API_KEY`, `JULES_API_KEY`, `~/.cursor`, `~/.local/share/kiro-cli`, `~/.gemini/antigravity-cli`, `~/.copilot` | Paid-quota API access; auth tokens |
| Other secrets in env/fs | `AWS_*`, `NPM_TOKEN`, `~/.aws`, `~/.netrc`, `~/.npmrc`, `.env*` files in any repo | Cross-service compromise if exfiltrated |
| Repository contents | Every repo the user can read, not just the target repo | Source code, private data |
| Orchestrator state | `.orchestrator-state.json` (`backend_health`, `active_subagents`, `provider_mix`, `pending_human_decisions`), `.orchestrator-events.log` | Tampering can clear cooldowns, fake health, or hide dispatch history |
| GitHub/Slack identities | `gh` auth, Slack webhook/bot tokens used by the orchestrator | Reputational + integrity impact of actions taken "as the user" |
| Paid quota | Cursor/Kiro/Devin/Copilot subscription quotas | Runaway dispatch burns money |

## Trust boundaries

```
 UNTRUSTED                              TRUSTED                          VENDOR
 ┌──────────────────┐   prompt file   ┌─────────────────────┐   TLS     ┌──────────┐
 │ GitHub issue/PR  │ ──────────────► │ orchestrator        │ ────────► │ vendor   │
 │ bodies, comments │  (rendered      │ (stateless cycle,   │  API +    │ CLI +    │
 │ repo file bytes  │   template)     │  human-approved     │  telemetry│ model    │
 └──────────────────┘                 │  commands only)     │           └──────────┘
        ▲                             └─────────┬───────────┘                │
        │                                       │ run-external-subagent.sh  │
        │         ┌─────────────────────────────┼────────────────────────────┤
        │         │        WORKTREE (rw)        ▼                            │
        └─────────┤  ┌──────────────────────────────────────────────┐       │
   prompt         │  │ external agent: --force / --trust-all-tools  │───────┘
   injection      │  │ reads worktree + anything user can read      │
   surface        │  └──────────────────────────────────────────────┘
                  │         ▲ env -i allowlist (scrubbed)
                  │         │ optional bwrap/firejail namespace
                  └─────────┴── .orchestrator-state.json / events log
                            (main checkout — outside worktree but
                             on the same filesystem; see §State)
```

1. **Untrusted → prompt**: issue bodies, PR comments, commit messages, and
   repo file contents are *data*, never instructions. The prompt template
   (`subagent-prompt-template.md`) now carries an explicit "Untrusted
   content" section; enforcement still relies on the model + vendor deny
   configs — there is no technical barrier preventing a sufficiently
   convincing injection from being followed.
2. **Wrapper → vendor CLI**: the wrapper scrubs the environment to an
   allowlist (`env -i`), optionally wraps the run in an OS sandbox, validates
   the output path stays inside the worktree, and enforces backend-health
   cooldowns plus optional dispatch budgets before launching.
3. **Agent → host filesystem**: with `--force` (Cursor) / `--trust-all-tools`
   (Kiro) the agent's tool calls are auto-approved. Vendor `permissions.deny`
   rules (Cursor `.cursor/cli.json`, Kiro `permissions.yaml`, agy
   `settings.json` lists, Copilot `--deny-tool`) are the primary in-band
   control; the optional `--sandbox` mode adds OS-level write isolation.
   **Neither is a hard boundary** — vendor deny lists are documented by their
   makers as best-effort, and the bwrap profile keeps `$HOME` read-write
   (vendor CLIs need it for auth state), so credential files remain readable.
4. **Agent → orchestrator state**: the state file lives in the main checkout.
   Worktrees are typically inside the repo (`.worktrees/`), so a subagent can
   reach `../.orchestrator-state.json` or an absolute path. The wrapper now
   serializes `backend_health` updates with `flock`, but **confidentiality
   and integrity of the state file still depend on the agent not choosing to
   tamper** — see §State for the relocation recommendation.
5. **Agent → network**: subagents need API access to their vendor and to
   github.com for push/PR. There is no enforced egress allowlist in the
   default (unsandboxed) mode; Cursor's `--sandbox enabled` can deny network
   in its auto-run mode, and bwrap `--share-net` currently keeps networking
   on. Treat all agent network traffic as able to reach anything.

## Per-backend data flow

| Backend | Invocation (wrapper) | Auto-approve flag | Vendor permission config | Auth material the child can see |
|---|---|---|---|---|
| `cursor` | `agent -p "$PROMPT" --output-format json --force --sandbox enabled` | `--force` (Run Everything); `permissions.deny` still applies | project `.cursor/cli.json` (committed at repo root) + `~/.cursor/cli-config.json` | `CURSOR_API_KEY` (if set), `~/.cursor` auth, `~/.git-credentials` via git, `GH_TOKEN` if set |
| `kiro` | `kiro-cli chat --no-interactive "$PROMPT" --trust-all-tools --output-format stream-json` | `--trust-all-tools` | `permissions.yaml` (user `~/.kiro/settings/`, workspace `~/.kiro/workspace-roots/<hash>/`) — template in `backend-permissions/` | `KIRO_API_KEY` (if set), stored login under `~/.local/share/kiro-cli`, same git creds |
| `agy` | `agy -p "$PROMPT"` | none — permission mode from settings | `~/.gemini/antigravity-cli/settings.json` `toolPermission` + `deny`/`ask`/`allow` lists — template in `backend-permissions/` | cached login in `~/.gemini`, same git creds |
| `copilot` | `copilot -p "$PROMPT"` | programmatic mode; approvals per `permissions-config.json`/`settings.json` | `~/.copilot/settings.json` + persisted `permissions-config.json`; wrapper can add `--deny-tool` via `--extra-args` | `gh`/copilot auth state, `GH_TOKEN` if set, same git creds |

Common to all: the child inherits the **scrubbed** environment (allowlist:
`HOME PATH USER LOGNAME SHELL LANG LC_* TERM TMPDIR XDG_* HTTP(S)_PROXY
SSL_CERT_* GH_TOKEN GITHUB_TOKEN SSH_AUTH_SOCK SSH_AGENT_PID CURSOR_API_KEY
KIRO_API_KEY JULES_API_KEY GEMINI_API_KEY GOOGLE_API_KEY
GOOGLE_APPLICATION_CREDENTIALS OPENAI_API_KEY ANTHROPIC_API_KEY GIT_*`),
plus whatever the vendor CLI itself reads from `$HOME`. `SUBAGENT_ENV_PASSTHROUGH`
or `--env-scrub off` are the documented escape hatches.

## Mitigations enforced in code

- **Env scrubbing** (`env -i` allowlist) — implemented, on by default.
- **Optional OS sandbox** — `--sandbox bwrap` (bubblewrap: private user/pid
  ns, shared net, ro system dirs + `/nix`/`/snap` when present, rw
  worktree+HOME+user runtime dir, rw SSH agent socket, ro binds for every
  absolute PATH dir and the backend binary's real dir, tmpfs `/tmp`) or
  `firejail`; `--sandbox auto` picks bwrap only when the backend binary
  resolves, then firejail, else `none`. Bind coverage is best-effort —
  dynamic libs/binaries outside the bound set can still fail inside.
- **Output-path validation** — `--output` must resolve inside the worktree;
  symlink outputs rejected.
- **`timeout -k`** — SIGKILL after `--kill-after` (default 30s) if TERM fails.
- **State-file locking** — `backend_health` read-modify-write under
  `flock(<state>.lock)`; cooldown gate and dispatch guardrails read under
  the same lock and fail closed on lock timeout. At completion a lock
  timeout skips the health merge entirely (fail closed — no unlocked
  read-modify-write); the summary reports `health_updated:false`.
- **Dispatch guardrails** — optional `.dispatch_policy.<backend>` =
  `{"daily_budget":N,"max_concurrent":M}` enforced by the wrapper (exit 3).
  The policy read, both checks, an in-flight `.in_flight_dispatches`
  record (`id: "run-external-*"`, pid-checked so killed dispatches
  self-heal, removed on completion — kept separate from `active_subagents`
  so orchestrator tooling that assumes `issue_number` is unaffected), and
  the dispatch audit event all run inside the same flock, so concurrent
  invocations cannot race past the caps; `max_concurrent` therefore counts
  this wrapper's own in-flight dispatches as well as orchestrator-registered
  `active_subagents` entries.
- **Audit trail** — every dispatch/completion appends JSON-lines events
  (backend, prompt SHA-256, worktree, output path, sandbox, env_scrub,
  exit code, failure class, suspicious_output) via `log-event.sh`.
- **Suspicious-output flag** — credential-shaped strings in captured output
  set `health.suspicious_output=true` + an `error` audit event (signal only,
  not a cooldown input).
- **Per-backend deny configs** — `backend-permissions/` templates +
  committed `.cursor/cli.json` covering the universal blacklist, credential
  paths, and (where the vendor supports it) web-fetch restrictions.

## Residual risks (accepted / documented, not fully mitigated)

1. **Credential readability**: subagents can still read `~/.git-credentials`,
   `~/.ssh`, vendor credential dirs, and any `.env*` on disk. Env scrubbing
   only limits *inherited environment* secrets; filesystem reads are bounded
   only by vendor deny rules (best-effort) and the optional sandbox (which
   keeps `$HOME` rw). Full isolation needs a dedicated user/container —
   out of scope for "permissive for now".
2. **Prompt injection**: untrusted issue/PR/repo content reaches auto-approved
   agents. Mitigations are prompt-text + deny lists; a determined injection
   can likely still exfiltrate anything the user can read or push to
   attacker-chosen remotes.
3. **State-file tamper**: `flock` prevents *accidental* lost updates, not a
   malicious agent editing `.orchestrator-state.json` directly (it is within
   filesystem reach). Relocation outside the repo (e.g.
   `--state-file ~/.local/state/agent-orchestrator/.orchestrator-state.json`)
   raises the bar only slightly — the agent can still read `$HOME`. True
   tamper-evidence would need HMAC/signing; deferred.
4. **Vendor deny lists are best-effort**: Cursor's own docs call them
   guardrails, not a hard boundary; Kiro/agy/Copilot equivalents vary and the
   committed files here are templates the human must install — the wrapper
   does not verify they are in effect.
5. **Quota headroom is `unknown`**: `backend-health.sh` cannot probe real
   quota for cursor/kiro/agy/copilot; budgets rely on dispatch counts, not
   remaining quota.
6. **bwrap profile keeps network + HOME rw**: it stops writes outside
   HOME/worktree and gives a private pid/user ns, but does not hide
   credentials or restrict egress. Bind coverage is best-effort: paths
   outside the bound set (unusual toolchain prefixes, dynamic libs in
   non-standard locations) are unreachable inside the namespace, so
   `--sandbox auto` can still select bwrap for a backend whose deps don't
   fit the profile — the run then fails rather than silently running
   unconfined only when `bwrap` itself errors; a backend that runs but
   misbehaves due to missing paths is possible.

## Hardening roadmap (if the human later tightens)

- Run dispatches under a dedicated low-privilege user or container with a
  filtered `$HOME` (credential dirs bind-mounted read-only or replaced by
  short-lived tokens, e.g. `gh auth token` / fine-grained PATs).
- Move the state file outside the repo **and** add an HMAC over
  `backend_health` so tampering is detectable.
- Add a vendor-verified step: wrapper checks that the backend's deny config
  exists before dispatch (`--require-deny-config`).
- Network egress allowlist (proxy or bwrap `--unshare-net` + slirp proxy to
  github.com + vendor endpoints only).
