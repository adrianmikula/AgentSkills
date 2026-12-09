# Build IntelliJ Plugin Skill

A skill for scaffolding, building, testing, and hardening JetBrains IntelliJ IDEA / IntelliJ Platform plugins with Kotlin/JVM and the IntelliJ Platform Gradle Plugin 2.x.

## What it covers

- Modern Gradle Kotlin DSL setup (`org.jetbrains.intellij.platform` 2.x), `plugin.xml` essentials, and single-source-of-truth versioning.
- A three-layer testing strategy: fast pure-JVM unit tests, IntelliJ fixture tests (`LightJavaCodeInsightFixtureTestCase` and friends) for PSI/editor/platform behaviour, and manual/CI smoke tests — plus performance budgets and mandatory negative tests.
- Compatibility mechanics: `since-build`/`until-build` build-number mapping, the Gradle-vs-plugin.xml override trap, verifying the built artifact inside the marketplace zip, and multi-IDE-version CI matrices.
- Platform gotchas: EDT/threading rules, PSI read actions, service scopes, declarative vs programmatic registration, per-language parser dispatch, licensing via the Marketplace Trial API, UI construction conventions, and debouncing high-frequency editor triggers.
- Agent-friendly environment conventions: JDK toolchain pinning (Gradle toolchain or mise), documented env vars, mock/stub modes for external services, portable commands with no machine-specific paths, and a complete `.gitignore`.
- Agent workflow conventions: command catalogue, verification ladder, common-issues doc, and human approval gates for publishing.

## Resources

- `resources/project-scaffold.md`
- `resources/testing-and-verification.md`
- `resources/ci-and-packaging.md`
- `resources/platform-patterns-and-gotchas.md`
- `resources/agent-workflow.md`
- `resources/templates/` — copyable `settings.gradle.kts`, `build.gradle.kts`, `gradle.properties`, `plugin.xml`, and fixture-test skeleton

## Usage

Invoke when creating a new IntelliJ plugin, migrating off the legacy `org.jetbrains.intellij` Gradle plugin 1.x, wiring `plugin.xml` extensions/actions/services, writing tests for platform code, setting up multi-version CI, debugging compatibility or packaging issues, or auditing a plugin for deprecated APIs and thread-safety violations.
