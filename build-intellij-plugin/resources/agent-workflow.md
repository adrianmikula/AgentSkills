# Agent Workflow for IntelliJ Plugin Projects

## Command catalogue

Document these in `docs/COMMANDS.md` so agents never guess:

```bash
./gradlew test              # unit + fixture tests (fast layer)
./gradlew check             # tests + static checks
./gradlew buildPlugin       # produces build/distributions/<name>-<version>.zip
./gradlew runIde            # launch sandboxed IDE with the plugin
./gradlew runIde -PdevMode=true   # if your plugin has a dev/license bypass flag
./gradlew verifyPlugin      # structural checks on the plugin artifact
./gradlew clean build       # full clean rebuild
```

Add project-specific variants (e.g. `-Pintellij.sinceBuild=...`, `-PpluginVersion=...`) and Windows equivalents if the team uses them. Note in the doc which commands are safe for agents to run unattended (build/test) vs which need human supervision (publish, signing).

Environment rules:

- Document every required tool and env var (`JAVA_HOME`, API keys, external CLI dependencies) in `docs/COMMANDS.md` or a `.env.example`. Agents must be able to discover prerequisites without asking.
- Never hardcode machine-specific paths in wrapper scripts (e.g. `JAVA_HOME=C:\Users\<name>\...`). Rely on `JAVA_HOME`/PATH detection or the toolchain pin described in `project-scaffold.md`.
- If the plugin depends on external services (APIs, LLMs, shell CLIs, network), provide a mock/stub mode selectable via system property or env var (e.g. `-Dmyplugin.mockMode=true` passed through `runIde` `jvmArgs`), and document it in the command catalogue. This keeps `runIde` demos, tests, and CI deterministic.

## Verification ladder

Never declare work done without climbing the ladder as far as the change requires:

1. `./gradlew test` — pure logic changes.
2. `./gradlew buildPlugin` + inspect built `plugin.xml` — any plugin.xml/compat/version change.
3. Fixture test added/passing — any PSI/editor/service behaviour change.
4. `./gradlew runIde` smoke test — UI, startup activities, tool windows, editor integration.
5. Marketplace checklist — only with explicit human approval.

## Documentation discipline

- `docs/architecture.md` — extension points used, service scopes, threading model.
- `docs/COMMON_ISSUES.md` — symptom → root cause → fix. Every production bug that took >15 min to diagnose gets an entry. This is the highest-ROI doc for future agents.
- `docs/COMMANDS.md` — the catalogue above.
- `AGENTS.md` or `CLAUDE.md` at repo root pointing agents at the docs and the verification ladder.

## Working agreements

- Small vertical slices: one extension point working end-to-end beats five half-wired features.
- Every bug fix ships with a regression test at the lowest layer that reproduces it.
- Compatibility-affecting changes (plugin.xml, since-build, dependencies, service scopes) get called out explicitly in the change summary — they have outsized blast radius.
- When in doubt about an IntelliJ API, check the SDK sources/javadoc for the **minimum supported** IDE version, not your local latest.
- No commits, pushes, or publishes without explicit human approval. Prepare the change, the verification evidence, and a draft commit message; let the human pull the trigger.

## Review checklist for agent-produced changes

- [ ] plugin.xml and Gradle metadata consistent; built artifact verified.
- [ ] No EDT blocking; PSI access inside read actions.
- [ ] Services registered in correct scope; listeners disposed.
- [ ] Per-language dispatch correct for any parsing/analysis code.
- [ ] Tests added at the right layer (unit vs fixture vs manual checklist).
- [ ] No secrets, generated files, sandbox dirs, or IDE caches staged.
- [ ] UI strings externalized; no hardcoded text.
- [ ] Docs updated (COMMANDS.md, COMMON_ISSUES.md, change-notes if user-visible).
