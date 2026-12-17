# External Subagent Backend Configs (Tier A)

Setup and configuration notes for the Tier-A external subagent backends supported by
`run-external-subagent.sh`. All of these are **full subagents**: they receive the same
prompt template as Devin subagents (`subagent-prompt-template.md`) and may escalate
decisions per the Decision-Classification Rubric. None of them are restricted to
mundane tasks.

> **Supply-chain note**: `cursor-agent`/`agent`, `kiro-cli`, `agy`, and `copilot` are
> closed-source vendor binaries. Where the vendor publishes checksums or signed
> releases, pin the version and verify the checksum at install time; record the
> pinned version in the repo's agent config docs. **Version upgrades require human
> approval** — do not auto-update these binaries as part of orchestration. If a
> backend starts behaving differently after a manual upgrade, re-verify its
> headless flags against this document.

## Backend selection

The orchestrator picks a backend per dispatch using `backend-health.sh` + the
`backend_health` section of the state file:

1. Run `backend-health.sh` (or read the last snapshot) — skip any backend with
   `cooldown_active: true` or `status: "unavailable"`.
2. Among remaining backends, prefer the one with the most quota headroom per the
   configured preference order (`subagent_backend_order` in repo/agent config).
3. Launch via `run-external-subagent.sh --backend <name> --worktree <path>
   --prompt-file <file>`; it enforces cooldowns again at launch time and records
   the outcome back into `backend_health`.

Default preference order suggestion: `devin` (baseline, already integrated) →
`agy` (free weekly quota) → `kiro` (free/cheap tier) → `copilot` (Copilot Free
credits) → `cursor` (paid subscription quota — use deliberately). Adjust to the
human's actual subscription mix.

## Security: permissions, env scrubbing, sandboxing

External backends run unattended with auto-approve flags (`--force`,
`--trust-all-tools`), so vendor permission configs are the primary in-band
control. See **`threat-model.md`** for the full asset/boundary analysis and
**`backend-permissions/`** for the committed deny-list configs:

- `.cursor/cli.json` is committed at the repo root and applies automatically
  in worktrees; `kiro-permissions.yaml`, `agy-settings.json`, and
  `copilot-permissions.md` are templates the human installs once.
- `run-external-subagent.sh` scrubs the child environment to an allowlist
  (`env -i`; override with `SUBAGENT_ENV_PASSTHROUGH` or `--env-scrub off`),
  supports `--sandbox bwrap|firejail|auto` OS-level isolation, validates that
  `--output` stays inside the worktree, serializes `backend_health` updates
  with `flock`, enforces optional `.dispatch_policy.<backend>`
  `{daily_budget, max_concurrent}` caps, and writes an audit event per
  dispatch/completion. Use `--dry-run` to inspect the resolved command and
  environment names without launching.
- The subagent prompt template marks all issue/PR/repo content as untrusted
  and documents the credential-exposure trade-off of the `~/.git-credentials`
  recipe.

---

## Devin (baseline)

No external setup — uses `run_subagent` profiles (`agent-profiles/worker.md`,
`reviewer.md`) and `devin -p` cycles. Quota signal: `/usage` in a Devin session
reports quota % remaining + overage for quota-billing users; `/session-stats` for
per-session detail. The orchestrator can run `/usage` itself and record the
snapshot in `backend_health.devin.quota_remaining_pct`.

## Cursor Agent CLI (`agent` / `cursor-agent`)

- **Install**: `curl https://cursor.com/install -fsS | bash` (binary `agent`;
  `cursor-agent` remains as alias). Windows: `irm 'https://cursor.com/install?win32=true' | iex`.
- **Auth**: `CURSOR_API_KEY` env var, `--api-key`, or interactive `agent login`.
  Headless/SSH sessions can also use stored login.
- **Headless**: `agent -p "<prompt>"` — print mode auto-infers on non-TTY.
  `--output-format json` emits one parseable result object; `--force`/`--yolo`
  allows unattended writes (**`permissions.deny` rules still apply under
  `--force`**); `--sandbox enabled` adds OS-level isolation; `--model` pins a
  model; `--resume`/`--continue` resumes sessions.
- **Permissions**: configure `permissions.allow`/`deny` in Cursor's CLI config so
  unattended runs cannot push, delete, or touch out-of-scope paths even with
  `--force`.
- **Quota**: no official non-interactive quota command (`/usage` is interactive
  only; `agent status` shows login identity). Community probes hit undocumented
  `api2.cursor.sh` dashboard endpoints — treat quota as `unknown` and track
  invocation counts in `backend_health.cursor` instead. Cursor consumes
  subscription quota (Included/Auto/API/On-Demand buckets on paid plans);
  **Copilot Free-style free tier does not apply — assume paid quota**.
- **Wrapper mapping**: `run-external-subagent.sh` runs
  `agent -p "$PROMPT" --output-format json --force --sandbox enabled`.

## Kiro CLI (`kiro-cli`)

- **Install**: `curl -fsSL https://cli.kiro.dev/install | bash`.
- **Auth**: interactive `kiro-cli` login (stored credentials), or `KIRO_API_KEY`
  env var — **API keys require a paid plan** (Pro/Pro+/Pro Max/Power); the free
  tier works via stored login only.
- **Headless**: `kiro-cli chat --no-interactive "<prompt>"` (piped stdin also
  works). Flags: `--output-format stream-json`, `--sandbox` (requires V3
  harness), `--v3`/`--v2`, `--trust-all-tools` (auto-approve — required for
  unattended runs since there is no human to approve prompts), `--agent`,
  `--mode`.
- **Permissions**: Kiro steering files and permission settings scope what tools
  may do; `--trust-all-tools` bypasses prompts, so keep dangerous operations in
  the deny/ask rules of the Kiro config rather than relying on the prompt.
- **Quota**: no official `kiro-cli usage` command yet (open feature request).
  Unofficial read-only probes exist: the `GetUsageLimits` internal API and the
  ACP method `_kiro/account/getUsage` via `kiro-cli acp` — verified working on
  CLI 3.x, but undocumented and breakable. `backend-health.sh` reports
  `quota_status: "unknown"`; a future probe script can fill it in.
- **Wrapper mapping**: `kiro-cli chat --no-interactive "$PROMPT"
  --trust-all-tools --output-format stream-json`.

## Antigravity CLI (`agy`)

- **Install**: `curl -fsSL https://antigravity.google/cli/install.sh | bash`
  (installs to `~/.local/bin/agy`; Linux glibc/musl, x86_64/arm64 — verified
  compatible with Debian 13 / glibc 2.41).
- **Auth**: one-time interactive `agy` login; over SSH it prints a URL + code
  flow. Headless `agy -p` uses cached credentials — run `agy` interactively
  once first or the headless run exits with `authentication required`.
- **Headless**: `agy -p "<prompt>"` — answer on stdout, diagnostics on stderr.
  `--mode` pins the permission mode (`auto` where available since v1.5.7;
  default falls back to `default` mode otherwise). Tool actions needing
  confirmation are handled by policy, not prompts.
- **Quota**: free $0 plan has a baseline quota refreshed **weekly**; paid
  Google AI Pro/Ultra refresh every 5 hours. No documented machine-readable
  quota probe → `unknown`; track usage in `backend_health.agy`.
- **Terms**: running unmodified `agy -p` as a tool/subagent from another harness
  is explicitly permitted by Google's FAQ. Repurposing the harness as a raw
  model proxy or pooling entitlements across users is not.
- **Wrapper mapping**: `agy -p "$PROMPT"`.

## GitHub Copilot CLI (`copilot`)

- **Install**: `curl -fsSL https://gh.io/copilot-install | bash`, or
  `brew install --cask copilot-cli`, or npm. Linux requires OpenSSL runtime
  libs (OpenSSL 3 pair — Debian 13 ships 3.x, verified OK).
- **Auth**: GitHub login. Headless/SSH: `copilot login --device-code` (device
  flow, no browser needed). Requires an active Copilot plan — **Copilot Free
  ($0) includes a monthly AI-credit allowance** with automatic model selection;
  paid plans get larger allowances. Org/enterprise admins can disable the CLI
  by policy.
- **Headless**: `copilot -p "<prompt>"` — programmatic mode runs the task and
  exits. Interactive modes (ask/execute, plan, Autopilot) are not used
  headless.
- **Quota**: usage counts against monthly GitHub AI Credits (1 credit = $0.01);
  no confirmed non-interactive quota command → `unknown`; track invocations.
- **Wrapper mapping**: `copilot -p "$PROMPT"`.

## Jules (cloud async — not a local dispatch target)

Jules is Google's async cloud coding agent: it clones the repo into a Google
Cloud VM, plans, executes multi-file changes, and opens its own PR. It does not
fit the local worktree/branch subagent model — treat it like the existing
cloud-agent path in the skill (Phase 2 "cloud agent" option), dispatched at the
**issue level**, not for in-worktree subtasks.

- **Access**: web app (jules.google.com), Jules Tools CLI, or REST API
  `https://jules.googleapis.com/v1alpha` (alpha; max 3 API keys per account,
  `X-Goog-Api-Key` header). GitHub integration via the Jules GitHub app or the
  `jules` issue label.
- **Free plan limits (published)**: 15 tasks per rolling 24h, 3 concurrent,
  Gemini 2.5 Pro. Pro/Ultra via Google AI plans: 100/300 tasks/day.
- **Fit**: good for fully-async, well-specified issues where the orchestrator
  wants zero local resource usage and accepts Jules owning the PR workflow.
  Not suitable when the task needs tight iteration with the orchestrator or
  shares an in-flight worktree.
- **Auth for API**: `JULES_API_KEY` env var (detected by `backend-health.sh`).

---

## Health, cooldowns, and failure classes

`run-external-subagent.sh` records every run into `backend_health.<backend>` in
the state file:

| Failure class | Trigger (stderr tail pattern match — stdout is excluded so task output can't false-positive) | Cooldown |
|---|---|---|
| `auth` | unauthorized / invalid key / login required / 401 / 403 | 24h, status `unavailable` — needs human credential fix |
| `quota_exceeded` | rate limit / quota / 429 / insufficient credits / 402 | immediate cooldown + exponential backoff 15m→6h cap; auto-recovers after `cooldown_until` |
| `transient` | anything else non-zero, incl. timeouts | exponential backoff 15m→1h cap |
| 3+ consecutive failures | any class | status `unavailable` + cooldown |

A backend with `cooldown_until` in the future or `status: "unavailable"` is
never dispatched to (exit code 3). After `cooldown_until` passes, the next
dispatch acts as a probe: success resets to `healthy`; failure re-applies
backoff. Quota exhaustion is expected and temporary — always record
`quota_reset_at` when a probe reveals it so the backend auto-recovers.

## Adding a new backend

1. Add binary resolution + auth probes to `backend-health.sh`.
2. Add a `case` branch in `run-external-subagent.sh` (command construction,
   failure classification is generic).
3. Document install/auth/headless flags/quota here.
4. Add the backend key to `backend_health` examples in
   `state-file-example.json` and the dispatch order config.
