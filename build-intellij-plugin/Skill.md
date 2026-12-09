---
name: build-intellij-plugin
description: Scaffold, build, test, and harden JetBrains IntelliJ IDEA / IntelliJ Platform plugins (Kotlin/JVM, IntelliJ Platform Gradle Plugin 2.x). Use when creating a new IntelliJ plugin, migrating off the deprecated org.jetbrains.intellij Gradle plugin 1.x DSL, wiring plugin.xml extensions/actions/services, writing fixture or unit tests for platform code, setting up multi-IDE-version CI, debugging since-build/until-build compatibility or marketplace packaging issues, or auditing a plugin for deprecated APIs and thread-safety violations.
version: 1.0.0
---

# Build IntelliJ Plugin

Build IntelliJ Platform plugins as typed, testable, agent-maintainable Kotlin/JVM codebases. Prefer the IntelliJ Platform Gradle Plugin 2.x (`org.jetbrains.intellij.plugin` / `org.jetbrains.intellij.platform`), declarative `plugin.xml` registration, platform services over singletons, background tasks over EDT blocking, and a verification ladder that goes from fast unit tests to IDE fixture tests to packaged-artifact checks before any marketplace publish.

## Operating model

Treat the repository as the source of truth. IntelliJ IDEA is a runtime and extension host, not the place to invent architecture. Keep durable decisions in docs, commands in a catalogue, recurring failures in a common-issues doc, and marketplace publishing behind explicit human approval.

Two files define the plugin contract and they can silently disagree: `plugin.xml` (what the IDE loads) and `build.gradle.kts` `patchPluginXml` (what the build injects). Any version, compatibility, or extension change must be verified in the **built artifact**, not just the sources.

## Workflow

### 1. Intake and architecture

Before writing code, establish:

- Plugin purpose and the IntelliJ surfaces it touches: tool window, editor integration (highlighters, gutters, inlay hints, intentions), project actions, notifications, settings pages, listeners.
- IDE compatibility floor: minimum `since-build` (product version + build number) and whether `until-build` should be open-ended.
- Kotlin vs Java for plugin code (Kotlin is the ecosystem default; Java is fine for small plugins).
- Test boundary: pure-JVM unit tests for logic, IntelliJ fixture tests for PSI/editor/platform interactions, and manual IDE smoke tests for UI.
- Distribution: local `runIde` only, JetBrains Marketplace zip, or both. Marketplace plugins that charge need the Marketplace Trial/licensing API — never a homegrown trial system.
- Third-party dependencies: every dependency must be declared `bundled`/`embedded` correctly or it will fail at runtime for end users.

For critical flows (state machines, persistence, licensing checks, network calls, scheduling), first consult the `upstream-reference` skill and mirror the documented contract of the platform API or chosen library.

### 2. Scaffold the repository

Create a conventional Gradle Kotlin DSL layout:

```text
src/main/kotlin/<package>/   # plugin code, organised by feature (actions/, ui/, services/, listeners/)
src/main/resources/META-INF/plugin.xml
src/main/resources/          # icons, .properties UI strings, config templates
src/test/kotlin/<package>/   # unit tests + fixture tests
config/ or gradle/           # optional analysis/tool configs
docs/                        # architecture, commands, common issues
```

Use the templates in `resources/templates/` (`settings.gradle.kts`, `build.gradle.kts`, `gradle.properties`, `plugin.xml`, fixture-test skeleton) as starting points, then adapt names and versions. Do not hand-edit generated directories such as `build/`, `.gradle/`, `sandbox/` run directories, or IDE distribution caches.

### 3. Build a vertical slice first

Implement one complete extension before broad features:

- One `plugin.xml` extension point (e.g. a project service + one action) wired end-to-end.
- `./gradlew buildPlugin` produces a zip; `runIde` launches a sandboxed IDE with the plugin.
- At least one fast unit test and one fixture test cover the critical logic.
- `./gradlew check` passes before expanding scope.

### 4. Harden platform-specific behavior

Apply the rules in the resources below. The highest-risk areas are: running PSI/IDE access on the EDT, registering services/extensions in the wrong scope, using APIs deprecated in the target `since-build`, silent parser failures across languages, version drift between `plugin.xml` and Gradle, and tests that pass locally but never exercise the platform.

### 5. Verify before review or publish

Minimum verification for code changes:

- `./gradlew test` (unit) and fixture tests pass.
- `./gradlew buildPlugin` succeeds and the zip contains expected resources.
- The **built** `plugin.xml` inside the zip has the intended `idea-version`, `<version>`, and extensions.
- `runIde` smoke test performed for UI/runtime-visible changes when feasible.
- No secrets, generated files, sandbox dirs, or IDE caches are committed.
- Security review: no bundled secrets, no unsafe deserialization of persisted state, no unvalidated external input reaching PSI/exec calls.

Publishing to the JetBrains Marketplace is production-impacting. Require explicit human approval and follow `resources/ci-and-packaging.md` for signing, obfuscation, and changelog (`<change-notes>`) requirements.

## Required resources

Load only the resources needed for the current phase:

| Need | Resource |
|------|----------|
| New repo layout, Gradle DSL, plugin.xml skeleton, naming/versioning rules | `resources/project-scaffold.md` |
| Unit tests, IntelliJ fixture tests, UI tests, negative tests, performance budgets | `resources/testing-and-verification.md` |
| since-build/until-build mechanics, multi-IDE CI matrix, artifact verification, marketplace packaging | `resources/ci-and-packaging.md` |
| EDT/threading, PSI rules, service scopes, deprecated APIs, listeners, common runtime failures | `resources/platform-patterns-and-gotchas.md` |
| Agent workflow, docs, verification ladder, human approval gates | `resources/agent-workflow.md` |
| Copyable Gradle/plugin.xml/test templates | `resources/templates/` |

## Non-negotiables

- Never run long analysis or I/O on the EDT; use `Task.Backgroundable`/`ProgressManager` and `ReadAction`/`runReadAction` for PSI.
- Register services and extensions declaratively in `plugin.xml`; look them up with `service<T>()`, never instantiate platform services manually.
- Use APIs available at your `since-build`; check deprecation status against the *minimum* supported IDE version, not the latest.
- Dispatch parsing/analysis per language — never feed one language's parser another language's source and assume failure detection.
- Single source of truth for versioning: Gradle property → `patchPluginXml` and `plugin.xml` `<version>` must match the built artifact.
- `plugin.xml` declared capabilities must match what the code actually implements — overclaiming in `<description>` causes marketplace review failures.
- No silent fallback logic. Log failures with enough context to diagnose them.
- No secrets in source control; licensing for paid plugins uses the Marketplace Trial API, not a custom trial counter.
- Exactly one `plugin.xml` under `src/main/resources/META-INF` and one build system per repo — no duplicated plugin descriptors or stale alternative build files.
- Document required tools/env vars; plugins depending on external services (APIs, LLMs, shell CLIs) provide a mock/stub mode so tests and `runIde` stay deterministic.
- No machine-specific paths in wrapper scripts — rely on `JAVA_HOME`/PATH or the pinned toolchain.
- Rate-limit or debounce expensive scans triggered by frequent editor events (typing, caret moves).
- No `git commit`, `git push`, force operation, branch deletion, or marketplace publish without explicit human approval.

## Output expectations

When using this skill:

- State the chosen architecture, target `since-build`, and why.
- Keep `SKILL.md`-level guidance concise; put detailed checklists/examples in `resources/`.
- For implementation work, report files changed, verification commands run, and any manual IDE steps still required.
- For debugging work, identify the root cause before changing code and preserve a regression test where practical.
- When touching compatibility or packaging, report the verified contents of the built `plugin.xml`, not just the source.
