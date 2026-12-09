# Build IntelliJ Plugin Skill

A skill for scaffolding, building, testing, and hardening JetBrains IntelliJ Platform plugins in **Java/JVM or Kotlin/JVM** with the IntelliJ Platform Gradle Plugin 2.x (`org.jetbrains.intellij.platform`).

## What it covers

- **Language choice**: explicit Java-vs-Kotlin decision guidance with pros/cons, interop rules, and per-language testing/build implications (`resources/language-choice.md`).
- Modern Gradle Kotlin DSL setup (`settings` plugin + `dependencyResolutionManagement`, `pluginConfiguration.ideaVersion` for since/until-build), `plugin.xml` essentials, and single-source-of-truth versioning.
- A three-layer testing strategy: fast pure-JVM unit tests, IntelliJ fixture tests (`LightJavaCodeInsightFixtureTestCase5` and JUnit 3/4 variants) for PSI/editor/platform behaviour, Starter/UI tests, and manual smoke tests — plus performance budgets and mandatory negative tests.
- Compatibility mechanics: `since-build`/`until-build` build-number rules, `strict-until-build`, the Gradle-vs-plugin.xml override trap, verifying the built artifact inside the marketplace zip, and multi-product/multi-IDE-version CI via `pluginVerification.ides` and `intellijPlatformTesting`.
- Mandatory **Plugin Verifier** gates (`verifyPlugin`, `verifyPluginProjectConfiguration`, `verifyPluginStructure`) and marketplace legal/UX requirements (EULA, privacy policy, logo, paid-plugin `productDescriptor` + `LicensingFacade`).
- Platform gotchas: EDT/threading and write-action rules, PSI/VFS lifecycle, indexing/dumb mode, service scopes and disposal, dynamic-plugin compatibility, plugin dependencies, remote-development/split mode, licensing, Credentials Store/`PasswordSafe`, and per-language parser dispatch.
- Agent-friendly environment conventions: JDK toolchain defaults, documented env vars, mock/stub modes for external services, portable commands, and a complete `.gitignore`.
- Agent workflow conventions: command catalogue, verification ladder, common-issues doc, and human approval gates for publishing.

## Resources

- `resources/language-choice.md` — Java vs Kotlin decision, pros/cons, interop, testing and build implications
- `resources/project-scaffold.md` — repo layout, current 2.x Gradle DSL, plugin.xml essentials, versioning, naming/packaging
- `resources/testing-and-verification.md` — unit/fixture/UI test layers, light vs heavy base classes, required test-framework deps, dumb-mode and performance guidance
- `resources/ci-and-packaging.md` — since/until-build mechanics, Plugin Verifier setup, CI matrices, artifact inspection, signing, marketplace checklist
- `resources/platform-patterns-and-gotchas.md` — threading/actions, dumb mode, services/listeners/disposal, dynamic plugins, dependencies, split mode, licensing/secrets, deprecation
- `resources/agent-workflow.md` — agent command catalogue, verification ladder, working agreements, review checklist
- `resources/templates/` — copyable `settings.gradle.kts`, `build.gradle.kts`, `gradle.properties`, `plugin.xml`, `.gitignore`, and fixture-test skeletons (Kotlin + Java)

## Usage

Invoke when creating a new IntelliJ plugin, choosing Java vs Kotlin for plugin code, migrating off the legacy `org.jetbrains.intellij` Gradle plugin 1.x, wiring `plugin.xml` extensions/actions/services, writing tests for platform code, setting up multi-product or multi-IDE-version CI, deciding on remote development/split mode, auditing dynamic-plugin compatibility, or preparing marketplace packaging, verification, licensing, and publishing.
