# Agent Workflow for IntelliJ Plugin Projects

## Command catalogue

Document these in `docs/COMMANDS.md` so agents never guess:

```bash
./gradlew test                          # unit + fixture tests (fast layer)
./gradlew check                         # tests + static checks
./gradlew buildPlugin                   # produces build/distributions/<name>-<version>.zip
./gradlew runIde                        # launch sandboxed IDE with the plugin
./gradlew runIdeBackend / runIdeFrontend / runIdeSplitMode   # split-mode runs, if applicable
./gradlew testUi                        # Starter UI tests, if configured
./gradlew verifyPluginProjectConfiguration   # plugin.xml/Gradle consistency
./gradlew verifyPluginStructure             # structural checks on the plugin
./gradlew verifyPlugin                      # Plugin Verifier vs configured IDEs
./gradlew printBundledPlugins / printBundledModules   # discover real plugin/module IDs
./gradlew clean build                    # full clean rebuild
```

Add project-specific variants (e.g. `-PintellijPlatformVersion=...`, `-Pintellij.sinceBuild=...`, `-PpluginVersion=...`) and Windows equivalents if the team uses them. Note in the doc which commands are safe for agents to run unattended (build/test/verify) vs which need human supervision (publish, signing, marketplace upload).

Environment rules:

- Document every required tool and env var (`JAVA_HOME` 17+ for Gradle, `ORG_GRADLE_PROJECT_*` secrets, external CLI dependencies) in `docs/COMMANDS.md` or a `.env.example`. Agents must be able to discover prerequisites without asking.
- Never hardcode machine-specific paths in wrapper scripts. Rely on `JAVA_HOME`/PATH or the toolchain defaults (the platform plugin configures the Java toolchain from the target IDE).
- If the plugin depends on external services (APIs, LLMs, shell CLIs, network, license servers), provide a mock/stub mode selectable via system property or env var, wired through `runIde`/`testIde` `jvmArgs` where needed, and document it in the command catalogue.

## Verification ladder

Never declare work done without climbing the ladder as far as the change requires:

1. `./gradlew test` — pure logic changes.
2. `./gradlew buildPlugin` + inspect built `plugin.xml` in the zip — any plugin.xml/compat/version/dependency change.
3. Fixture test added/passing — any PSI/editor/service/index behaviour change.
4. `./gradlew verifyPluginProjectConfiguration verifyPluginStructure` — cheap packaging sanity on every plugin change.
5. `./gradlew verifyPlugin` — before any release or compatibility/dependency-affecting change.
6. `./gradlew runIde` smoke test — UI, startup activities, tool windows, editor integration; `runIdeSplitMode`/`testUi` when remote dev or UI automation applies.
7. Marketplace checklist (`ci-and-packaging.md`) — only with explicit human approval.

## Documentation discipline

- `docs/architecture.md` — language choice (Java/Kotlin and why), target products, extension points used, service scopes, threading model, split-mode decision.
- `docs/COMMON_ISSUES.md` — symptom → root cause → fix. Every production bug that took >15 min to diagnose gets an entry. Highest-ROI doc for future agents.
- `docs/COMMANDS.md` — the catalogue above.
- `AGENTS.md` or `CLAUDE.md` at repo root pointing agents at the docs and the verification ladder.

## Working agreements

- **Decide before building**: language (Java vs Kotlin — see `resources/language-choice.md`), target products, `since-build` floor, `until-build` policy, remote-development/split-mode stance, paid vs free. Record decisions in `docs/architecture.md`.
- Small vertical slices: one extension point working end-to-end beats five half-wired features.
- Every bug fix ships with a regression test at the lowest layer that reproduces it.
- Compatibility-affecting changes (plugin.xml, since-build, dependencies, service scopes, dynamic-plugin eligibility) get called out explicitly in the change summary — they have outsized blast radius.
- When in doubt about an IntelliJ API, check the SDK sources/javadoc for the **minimum supported** IDE version, not your local latest.
- No commits, pushes, or publishes without explicit human approval. Prepare the change, the verification evidence, and a draft commit message; let the human pull the trigger.

## Review checklist for agent-produced changes

- [ ] Language choice recorded; source sets, tests, and docs consistent with it.
- [ ] plugin.xml and Gradle metadata consistent; **built** `plugin.xml` inside the zip verified (since/until-build, version, depends, product-descriptor).
- [ ] `verifyPluginProjectConfiguration` + `verifyPluginStructure` pass; `verifyPlugin` run for compat/dependency changes.
- [ ] No EDT blocking; PSI reads inside read actions; PSI/doc mutation inside write action + command on EDT.
- [ ] No cached `PsiElement`/`Document` across actions; `SmartPsiElementPointer`/validity checks used.
- [ ] Dumb-mode handled (`DumbAware`/`DumbService`/index guards) for any project-wide analysis.
- [ ] Services in correct scope (`@Service` light services preferred); listeners stateless and connected to a parent disposable; nothing leaks.
- [ ] Dynamic-plugin rules respected or `<require-restart>` documented.
- [ ] Gradle deps and `<depends>` in sync; optional deps guarded at runtime.
- [ ] Split-mode/remote-development decision documented; frontend/backend code separated if needed.
- [ ] Secrets via Credentials Store/`PasswordSafe`; nothing sensitive persisted or logged.
- [ ] Licensing uses `LicensingFacade`/Check License + `productDescriptor` for paid plugins — no custom trial logic.
- [ ] Per-language dispatch correct for any parsing/analysis code.
- [ ] Tests added at the right layer (unit vs fixture vs UI vs manual checklist); fixture base class matches JUnit version and required `testFramework` deps are declared.
- [ ] No secrets, generated files, sandbox dirs, `.intellijPlatform/` caches, or IDE artifacts staged.
- [ ] UI strings externalized; no hardcoded text; localization-ready.
- [ ] Icons valid: plugin logo is `META-INF/pluginIcon.svg(_dark)` (no `icon` attr on `<idea-plugin>`); every action/extension `icon=` resolves via path, Icons class, or `AllIcons`; variants named correctly; referenced files present in the built zip.
- [ ] Docs updated (COMMANDS.md, COMMON_ISSUES.md, architecture decisions, change-notes if user-visible).
