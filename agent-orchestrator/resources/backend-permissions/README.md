# Per-backend permission / deny configurations (Tier-A external subagents)

`run-external-subagent.sh` launches vendor CLIs with unattended auto-approve
flags (`--force` for Cursor, `--trust-all-tools` for Kiro). Vendor permission
systems are the only in-band control over what those agents may do — prompt
text alone is not enforcement. This directory holds the deny-list
configs referenced by `../external-agent-configs.md` and `../threat-model.md`.

> **Important**: vendor deny lists are *best-effort guardrails*, not a hard
> security boundary (Cursor's own docs say so). Installing these configs is
> necessary but not sufficient — see `../threat-model.md` §Residual risks.

## Coverage vs. the universal blacklist

Every config below attempts to cover:

- **Universal blacklist**: destructive system commands (`rm -rf` family,
  `dd`, `mkfs`, `fdisk`, `parted`, shutdown/reboot), risky git commands
  (`push --force`/`-f`/`--force-with-lease`, `rebase`, `reset --hard`,
  `clean`, `branch -d/-D`).
- **Credential paths**: `~/.git-credentials`, `~/.ssh`, `~/.aws`, cloud
  config dirs, `.env*`, key/cert material, `.netrc`/`.npmrc`/`.pypirc`.
- **Network egress**: limited to what each vendor's permission model can
  express (see per-backend notes — shell-level egress cannot be restricted
  by command rules alone; use `--sandbox`/proxy for that).

## Files

| File | Backend | Install location | Auto-applies in worktrees? |
|---|---|---|---|
| `../../.cursor/cli.json` | Cursor (`agent`/`cursor-agent`) | committed at repo root — Cursor reads `<project>/.cursor/cli.json` automatically | **Yes** — worktrees share the file |
| `kiro-permissions.yaml` | Kiro (`kiro-cli`) | `~/.kiro/settings/permissions.yaml` (user scope) or the workspace-scoped `~/.kiro/workspace-roots/<hash>/permissions.yaml` | No — copy manually; user scope covers all projects |
| `agy-settings.json` | Antigravity (`agy`) | merge into `~/.gemini/antigravity-cli/settings.json` | No — copy/merge manually |
| `copilot-permissions.md` | Copilot (`copilot`) | `~/.copilot/settings.json` / persisted `permissions-config.json`; optional `--deny-tool` args via wrapper `--extra-args` | No — see notes |

## Cursor — `.cursor/cli.json` (committed)

Already committed at the repository root; Cursor CLI picks it up for any
session whose working directory is inside this repo (including worktrees).
Permission tokens: `Shell(cmd)`, `Read(glob)`, `Write(glob)`,
`WebFetch(domain)`, `Mcp(server:tool)`; **deny always wins over allow, and
deny rules still apply under `--force`**.

Notes:

- `Shell(rm)` denies *all* `rm` — stricter than the prompt blacklist
  (which only forbids recursive/flagged/wildcard forms). Remove it if it
  proves too restrictive; there is no documented arg-level glob for
  `Shell()` beyond the `command:args` syntax, whose exact semantics should
  be verified against `cursor.com/docs/cli/reference/permissions`.
- `Shell(git push --force)`-style entries assume the `command:args` matching
  documented by Cursor; if arg matching is not supported they simply never
  match (harmless) — the base `Shell(git)` is intentionally NOT denied
  because subagents must push branches and open PRs.
- `Read`/`Write` globs are workspace-relative best-effort; absolute-path
  credential files outside the workspace may not match — the OS sandbox
  (`--sandbox bwrap` on the wrapper) is the stronger control.
- `WebFetch` is intentionally unrestricted: subagents legitimately fetch
  documentation. Egress restriction requires network-level controls.

## Kiro — `kiro-permissions.yaml`

Kiro CLI V3 uses capability rules (`fs_read`, `fs_write`, `shell`,
`web_fetch`, `web_search`, `mcp`, `subagent`, …) with `match` globs and
`effect: deny|ask|allow|evaluate`. `--trust-all-tools` bypasses prompts but
`permissions.yaml` deny rules still apply.

- User scope: `~/.kiro/settings/permissions.yaml` — applies to every project.
- Workspace scope: `~/.kiro/workspace-roots/<hash>/permissions.yaml` — the
  `<hash>` is derived from the workspace root; find it by running kiro-cli
  once in the repo or checking the directory after first launch.
- Agent profiles can also embed a `permissions.rules` block
  (`.kiro/agents/*.json` or equivalent profile config) — useful for a
  repo-scoped profile committed alongside this repo.

Shell `match` patterns are command-prefix globs, so rules like
`git push --force*` cover flag variants.

## Antigravity (`agy`) — `agy-settings.json`

`agy` reads `~/.gemini/antigravity-cli/settings.json`. Sensitive operations
are permission resources formatted `action(target)` evaluated against
`deny`/`ask`/`allow` lists (priority: deny > ask > allow). Actions include
`read_file(path|dir|*)`, `write_file(path|*)`, `command(prefix|regex:…|*)`,
`read_url(domain|*)`, `execute_url(domain|*)`, `unsandboxed(…)`, `mcp(…)`.

The template uses `command(prefix)` and `read_file`/`write_file` globs.
**Verify the exact list key names** (`deny`/`ask`/`allow` at top level vs.
nested under a `permissions` object) against `agy /permissions` or
`antigravity.google/docs/permissions` for the installed version before
enforcing — the schema has moved between releases.

`agentMode`/`toolPermission` are deliberately left to the human: `auto`
mode already sandboxes commands where supported; `request-review` would
deadlock headless `agy -p` runs (nobody to approve), so do not set it for
the dispatch path without testing.

## GitHub Copilot CLI — `copilot-permissions.md`

Copilot CLI has no committed project-level deny file; controls are:

- `~/.copilot/settings.json` and persisted approvals in
  `~/.copilot/permissions-config.json` (scoped per repo/directory).
- CLI flags `--allow-tool` / `--deny-tool` / `--allow-all-tools` /
  `--allow-all-paths`. `--deny-tool` takes precedence.
- Programmatic `copilot -p` runs use assisted permissions rather than
  blanket approval.

The wrapper does not pass `--allow-all-tools`, so Copilot's default manual/
assisted approval applies — but unattended runs cannot answer prompts, so
unapproved actions are auto-denied (which may also block legitimate work;
pre-approve the needed tools in `permissions-config.json` by running
`copilot` interactively once in the repo).

`--deny-tool='shell(<command>)'` args can be injected via the wrapper's
`--extra-args`, but `--extra-args` is word-split (no quote preservation), so
multi-word patterns are fragile — prefer persisted `permissions-config.json`
entries for anything beyond single tokens.

## Verification checklist (human)

- [ ] `.cursor/cli.json` present at repo root (done — committed).
- [ ] `kiro-permissions.yaml` copied to `~/.kiro/settings/permissions.yaml`.
- [ ] `agy-settings.json` merged into `~/.gemini/antigravity-cli/settings.json`.
- [ ] Copilot `permissions-config.json` seeded via one interactive run.
- [ ] Re-run `run-external-subagent.sh --dry-run` per backend and confirm
      `sandbox`/`env_scrub` fields look as intended.
