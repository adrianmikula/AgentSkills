# GitHub Copilot CLI permissions

Copilot CLI (`copilot -p`) has no committed project-level deny file. Controls
available to the orchestrator:

## 1. Persisted config (recommended)

- User settings: `~/.copilot/settings.json` (or `$COPILOT_HOME/settings.json`).
- Persisted approvals: `~/.copilot/permissions-config.json` — repo/directory
  scoped allow entries created by choosing "don't ask again" in an
  interactive session.

There is no documented user-facing **deny list file**; denials are expressed
via CLI flags or enterprise policy. Seed `permissions-config.json` by running
`copilot` interactively once inside the target repo and approving the
routine tool set (git status/diff/add/commit/push of feature branches, file
writes inside the repo, read-only shell commands).

## 2. CLI flags via the wrapper

`run-external-subagent.sh --extra-args` can inject flags, e.g.:

```bash
--extra-args "--deny-tool=shell(git push --force) --deny-tool=shell(rm -rf)"
```

Caveats:

- `--deny-tool` takes precedence over `--allow-tool`/`--allow-all-tools`.
- `--extra-args` is word-split without quote preservation — patterns
  containing spaces or quotes are fragile. Prefer single-token patterns or
  the persisted config for complex rules.
- The wrapper does NOT pass `--allow-all-tools`; programmatic `-p` runs use
  assisted/manual permissions, and unattended prompts auto-deny.

## 3. Recommended deny-tool patterns (universal blacklist)

```
shell(rm -rf)   shell(rm -fr)   shell(rm -r)
shell(dd)       shell(mkfs)     shell(fdisk)    shell(parted)
shell(shutdown) shell(reboot)   shell(halt)     shell(poweroff)
shell(git push --force)   shell(git push -f)
shell(git push --force-with-lease)
shell(git rebase)        shell(git reset --hard)
shell(git clean)         shell(git branch -d)   shell(git branch -D)
```

Exact `shell(...)` pattern syntax follows Copilot's permission-rule grammar
(command-prefix matching); verify against
`docs.github.com/en/copilot/reference/cli-command-reference` for the
installed version.

## 4. Credential paths / egress

Copilot reads files through its file tools under the same permission rules;
there is no separate read-path deny list in user config. Mitigations:

- Run dispatches with `--sandbox bwrap` (wrapper) for OS-level write
  isolation.
- Rely on env scrubbing (on by default) so `GH_TOKEN`/`GITHUB_TOKEN` are the
  only git credentials in the child's environment; `~/.git-credentials`
  remains readable — same residual risk documented in `../threat-model.md`.
- URL approvals persist in `settings.json` `allowedUrls`; keep it minimal.
