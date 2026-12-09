---
name: build-intellij-plugin
description: Scaffold, build, test, and harden JetBrains IntelliJ Platform plugins (Java/JVM or Kotlin/JVM, IntelliJ Platform Gradle Plugin 2.x). Use when creating a new IntelliJ plugin, migrating off the Gradle IntelliJ Plugin 1.x DSL, choosing Java vs Kotlin for plugin code, wiring plugin.xml extensions/actions/services, writing fixture or unit tests for platform code, setting up multi-product or multi-IDE-version CI, deciding on remote development/split mode, debugging since-build/until-build or plugin dependency issues, auditing dynamic-plugin compatibility, or preparing marketplace packaging, verification, licensing, and publishing.
version: 1.0.0
---

# Build IntelliJ Plugin

Build IntelliJ Platform plugins as typed, testable, agent-maintainable **Java/JVM or Kotlin/JVM** codebases. Either language is a valid choice; do not default silently. Prefer the IntelliJ Platform Gradle Plugin 2.x (`org.jetbrains.intellij.platform`), declarative `plugin.xml` registration, platform services over singletons, background tasks over EDT blocking, explicit product/dependency decisions, and a verification ladder that goes from fast unit tests to IDE fixture tests to packaged-artifact and Plugin Verifier checks before any marketplace publish.

## Operating model

Treat the repository as the source of truth. IntelliJ IDEA is one runtime and extension host, not the place to invent architecture. Keep durable decisions in docs, commands in a catalogue, recurring failures in a common-issues doc, and marketplace publishing behind explicit human approval.

Three files define the plugin contract and can silently disagree: `plugin.xml` (what the IDE loads), `build.gradle.kts` `pluginConfiguration`/`dependencies` (what the build injects), and the built artifact (what users and Marketplace actually receive). Any version, compatibility, product, dependency, or extension change must be verified in the **built artifact**, not just the sources.

## Workflow

### 1. Intake and architecture

Before writing code, establish:

- Plugin purpose and the IntelliJ surfaces it touches: tool window, editor integration (highlighters, gutters, inlay hints, intentions, inspections), project actions, notifications, settings pages, listeners, run configurations, custom language support, or LSP.
- Target products and modules: IntelliJ IDEA only, all compatible JetBrains IDEs, or specific products. Declare the minimum `com.intellij.modules.*`/plugin dependencies actually required.
- IDE compatibility floor: minimum `since-build` (product version + build number), whether `until-build` should be open-ended, and whether `strict-until-build` is needed for per-major-version release channels.
- **Java vs Kotlin for plugin code.** Read `resources/language-choice.md`, choose explicitly, and record the decision. Kotlin is the ecosystem default for new plugins, but Java is fully supported and often simpler for small/interop-heavy plugins.
- Test boundary: pure-JVM unit tests for logic, IntelliJ fixture tests for PSI/editor/platform interactions, Starter/UI tests for real IDE behavior, and manual smoke tests for marketplace-zip or multi-product issues.
- Distribution: local `runIde` only, JetBrains Marketplace zip, custom plugin repository, or both. Paid Marketplace plugins require `product-descriptor` metadata plus JetBrains `LicensingFacade`/Check License verification calls — never a homegrown trial system.
- Third-party dependencies: every dependency must be declared `bundled`/`embedded` correctly or it will fail at runtime for end users.
- Remote development/split mode: decide whether the plugin must work in Split Mode now, later, or is backend-only by design. If UI/typing assistance matters, plan frontend/backend/shared modules instead of assuming a monolith.

For critical flows (state machines, persistence, licensing checks, network calls, scheduling), first consult the `upstream-reference` skill and mirror the documented contract of the platform API or chosen library.

### 2. Scaffold the repository

Create a conventional Gradle Kotlin DSL layout in the chosen JVM language:

```text
src/main/java/<package>/     # Java plugin code, organised by feature
# or
src/main/kotlin/<package>/   # Kotlin plugin code, organised by feature
src/main/resources/META-INF/plugin.xml
src/main/resources/          # icons, messages*.properties, config templates
src/test/java/<package>/     # Java unit + fixture tests
# or
src/test/kotlin/<package>/   # Kotlin unit + fixture tests
docs/                        # architecture, commands, common issues
```

Use the templates in `resources/templates/` (`settings.gradle.kts`, `build.gradle.kts`, `gradle.properties`, `plugin.xml`, fixture-test skeletons) as starting points, then adapt product, language, versions, and plugin metadata. Do not hand-edit generated directories such as `build/`, `.gradle/`, `.intellijPlatform/sandbox/`, or IDE distribution caches.

### 3. Build a vertical slice first

Implement one complete extension before broad features:

- One `plugin.xml` extension point (e.g. a service + one action) wired end-to-end.
- `./gradlew buildPlugin` produces a zip; `runIde` launches a sandboxed IDE with the plugin.
- At least one fast unit test and one fixture test cover the critical logic.
- `./gradlew check`, `./gradlew verifyPluginProjectConfiguration`, and `./gradlew verifyPluginStructure` pass before expanding scope.

### 4. Harden platform-specific behavior

Apply the rules in the resources below. The highest-risk areas are: running PSI/IDE access on the wrong thread or without required locks/actions, registering services/extensions in the wrong scope, using APIs deprecated in the target `since-build`, silent parser failures across languages, version/product/dependency drift between `plugin.xml` and Gradle, dynamic-plugin violations, split-mode/remote-development assumptions, and tests that pass locally but never exercise the platform.

### 5. Verify before review or publish

Minimum verification for code changes:

- `./gradlew test` (unit + configured fixture tests) and `./gradlew check` pass.
- `./gradlew buildPlugin` succeeds and the zip contains expected resources.
- `./gradlew verifyPluginProjectConfiguration` and `./gradlew verifyPluginStructure` pass.
- `./gradlew verifyPlugin` runs against configured floor/current/latest/product IDEs and has no unexplained compatibility or missing-dependency failures.
- The **built** `plugin.xml` inside the zip has the intended `idea-version`, `<version>`, product/dependency metadata, and extensions.
- `runIde` smoke test performed for UI/runtime-visible changes when feasible; use `testUi`/Starter tests for automatable UI flows.
- No secrets, generated files, sandbox dirs, or IDE caches are committed.
- Security review: no bundled secrets, Credentials Store/`PasswordSafe` for secrets, no unsafe deserialization of persisted state, no unvalidated external input reaching PSI/exec calls, and explicit consent before telemetry/data transfer.

Publishing to the JetBrains Marketplace is production-impacting. Require explicit human approval and follow `resources/ci-and-packaging.md` for signing, obfuscation, Plugin Verifier, changelog (`<change-notes>`), EULA/privacy/source-link, and first-upload/manual-publish requirements.

## Required resources

Load only the resources needed for the current phase:

| Need | Resource |
|------|----------|
| Java vs Kotlin decision, interoperability, testing/style trade-offs | `resources/language-choice.md` |
| New repo layout, Gradle DSL, plugin.xml skeleton, naming/versioning/product/dependency rules | `resources/project-scaffold.md` |
| Unit tests, IntelliJ fixture tests, UI tests, negative tests, performance budgets | `resources/testing-and-verification.md` |
| since-build/until-build mechanics, multi-product CI matrix, Plugin Verifier, artifact verification, marketplace packaging/legal/signing/publishing | `resources/ci-and-packaging.md` |
| EDT/threading, PSI/VFS lifecycle, indexing/dumb mode, service scopes, listeners/disposal, dynamic plugins, dependencies, remote development, licensing/secrets, deprecated APIs, common runtime failures | `resources/platform-patterns-and-gotchas.md` |
| Agent workflow, docs, verification ladder, human approval gates | `resources/agent-workflow.md` |
| Copyable Gradle/plugin.xml/test templates | `resources/templates/` |

## Non-negotiables

- Choose Java or Kotlin explicitly; record the decision and keep source sets, tests, and docs consistent with it.
- Never run long analysis or I/O on the EDT; use `Task.Backgroundable`/`ProgressManager`/coroutines and `ReadAction.compute`/suspending `readAction` for PSI reads.
- Mutate PSI/documents only inside write actions and commands on the EDT; handle read-only files and formatting/import rules correctly.
- Respect dumb mode: use `DumbAware`, `DumbService`, `DumbAwareAction`, and index/stub APIs only when indexes are ready.
- Register services and extensions in the correct scope. Prefer `@Service` light services for internal services; use `plugin.xml` services only when overrides, test/headless implementations, or plugin API exposure are required.
- Declare only the product/module/plugin dependencies actually used, and keep Gradle dependencies and `plugin.xml` `<depends>` in sync.
- Use APIs available at your `since-build`; check deprecation status against the *minimum* supported IDE version, not the latest.
- Dispatch parsing/analysis per language — never feed one language's parser another language's source and assume failure detection.
- Single source of truth for version/product metadata: configure `pluginConfiguration` in Gradle and verify the built artifact.
- `plugin.xml` declared capabilities must match what the code actually implements — overclaiming in `<description>` causes marketplace review failures.
- Aim for dynamic-plugin compatibility unless there is a documented reason not to: no components, unique action group IDs, dynamic extension points only, `Configurable.WithEpDependencies`, no service overrides, and `require-restart="true"` for native/incompatible changes.
- Decide remote development/split mode explicitly; do not assume backend-only behavior is acceptable for UI/typing features.
- Store secrets with Credentials Store/`PasswordSafe`/`CredentialAttributes`, never in `PersistentStateComponent` or source control; disable roaming for sensitive state.
- Paid Marketplace plugins use `product-descriptor` plus JetBrains `LicensingFacade`/Check License calls, not a custom trial counter or homegrown license server.
- No silent fallback logic. Log failures with enough context to diagnose them.
- Icons have two distinct mechanisms: plugin logo = `META-INF/pluginIcon.svg(_dark)` auto-discovered (never an `icon` attribute on `<idea-plugin>`); action/toolwindow icons resolve via leading-slash path, Icons-class constant, or `AllIcons` — verify every `icon=` reference actually resolves and ships in the built zip.
- Exactly one `plugin.xml` under `src/main/resources/META-INF` and one build system per repo — no duplicated plugin descriptors or stale alternative build files.
- Document required tools/env vars; plugins depending on external services (APIs, LLMs, shell CLIs) provide a mock/stub mode so tests and `runIde` stay deterministic.
- No machine-specific paths in wrapper scripts — rely on `JAVA_HOME`/PATH or the pinned toolchain.
- Rate-limit or debounce expensive scans triggered by frequent editor events (typing, caret moves).
- No `git commit`, `git push`, force operation, branch deletion, or marketplace publish without explicit human approval.

## Output expectations

When using this skill:

- State the chosen language (Java or Kotlin), target products, `since-build`, remote-development decision, and why.
- Keep `Skill.md`-level guidance concise; put detailed checklists/examples in `resources/`.
- For implementation work, report files changed, verification commands run, and any manual IDE steps still required.
- For debugging work, identify the root cause before changing code and preserve a regression test where practical.
- When touching compatibility, dependencies, or packaging, report the verified contents of the built `plugin.xml` and Plugin Verifier results, not just the source.
