# Testing and Verification

IntelliJ plugins need **three distinct test layers**. Plain JUnit tests alone give false confidence — they never load `plugin.xml`, never create a real `Project`, and never touch PSI.

## Layer 1 — Pure JVM unit tests (fast, deterministic)

For logic that doesn't need the IDE: scoring, parsing of your own formats, string processing, config loading, state machines, licensing-state logic.

- Keep total runtime under a few seconds; no IDE startup, no network, no filesystem outside temp dirs.
- Mock all external services (LLM clients, HTTP, filesystem, license servers). Provide a fake/stub implementation behind your own interface.
- **Fakes must be non-degenerate.** A mock that returns zeros, empty collections, or placeholder strings can make broken production code look tested. Assert that fixtures exercise the path they claim to cover — a test that only asserts "a result exists" will pass against a mock returning constant defaults.
- Use JUnit 5 (`useJUnitPlatform()`); kotlin-test assertions are fine for Kotlin. Java tests use `org.junit.jupiter` directly.
- **Negative tests are mandatory**: for every detector/checker, add tests proving good/clean input produces *no* findings.
- One test class per feature area; when you add support for a new language/input type, add a dedicated test class for it.
- Use realistic fixtures: small embedded source strings or fixture files under `src/test/resources/`. Golden-file comparisons are good for structured output.
- For plugins with external dependencies, run tests against the mock/stub mode (system property or env var) so the suite stays deterministic with no network or credentials.
- Kotlin coroutine code: inject/test dispatchers or use `runTest` at boundaries; never leave real `Dispatchers.Default`/`EDT` work unawaited during fixture teardown.

## Layer 2 — IntelliJ platform fixture tests

For anything touching PSI, editors, project model, services, indexes, or dumb mode.

### Light vs heavy — get the base class right

- **Light tests reuse a project** from the previous test when possible — always prefer them.
  - `LightPlatformTestCase` / `BasePlatformTestCase` — platform-only tests, **no Java PSI**.
  - `LightJavaCodeInsightFixtureTestCase` (JUnit 3), `LightJavaCodeInsightFixtureTestCase4` (JUnit 4), `LightJavaCodeInsightFixtureTestCase5` (JUnit 5) — tests needing Java PSI/editor fixtures.
- **Heavy tests create a new project per test** — slow; use only when the test genuinely needs full project setup:
  - `HeavyPlatformTestCase` for platform-heavy scenarios.
  - `JavaCodeInsightFixtureTestCase` variants when you need real on-disk multi-module projects, facets, or SDKs (`LightProjectDescriptor`/`DefaultLightProjectDescriptor` can't express them).
- `BasePlatformTestCase` is a **light** test base — do not describe it as "heavier". `HeavyPlatformTestCase` is the heavy one.

### Required Gradle wiring

Fixture tests need explicit `test-framework` dependencies — they are **not** on the classpath by default:

```kotlin
dependencies {
    intellijPlatform {
        intellijIdea("2025.2")
        bundledPlugin("com.intellij.java")          // Java PSI tests only
        testFramework(TestFrameworkType.Platform)
        testFramework(TestFrameworkType.Plugin.Java) // Java PSI/JVM tests only
        // Other plugin test frameworks exist (Plugin.Kotlin, Plugin.Maven,
        // Plugin.JavaScript, ...) — add only what you use.
    }
    testImplementation(platform("org.junit:junit-bom:5.14.5"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    // For JUnit3/4 base classes also add:
    // testImplementation("junit:junit:4.13.2")
    // testRuntimeOnly("org.junit.vintage:junit-vintage-engine")
}
tasks.test { useJUnitPlatform() }
```

Match the fixture base class to the JUnit version: `...TestCase5` + jupiter + `useJUnitPlatform()`; `...TestCase4`/`TestCase` (JUnit3) + vintage engine. Mixing a JUnit3 base class with only the jupiter engine yields "no tests found".

### Writing fixture tests

- Obtain the fixture via `fixture` (`...TestCase5`) or `myFixture` (JUnit3/4 bases); create files with `fixture.configureByText("A.java", "...")`, assert on `fixture.file`, `fixture.editor`, `fixture.project`.
- **PSI/document access**: use `ReadAction.compute { }` (or the suspending `readAction` in Kotlin) for reads; PSI *mutation* needs a write action + command — see `platform-patterns-and-gotchas.md`.
- For PSI-modifying features, run `PsiTestUtil.checkFileStructure(file)` (or `fixture.checkResult(...)` for highlighting/intentions) so formatting and tree integrity are verified.
- Services registered only in `plugin.xml` won't exist in fixture tests unless the plugin descriptor is loaded — use the platform's plugin-descriptor test support or register test doubles manually.
- **Dumb-mode tests**: if your code implements `DumbAware`, add a test that runs it while indexes are unavailable (`DumbService` test helpers / `myFixture.performInDumbMode`-style APIs where available) to prove the guarded path works.
- Dispose everything the test creates; `Disposer` leaks cause flaky cross-test state.

### Common fixture pitfalls

- Code calling `ApplicationManager.getApplication().invokeLater` — assertions race the EDT. Make the code under test synchronous/testable or await/latch in the test.
- `LightJavaCodeInsightFixtureTestCase5` and friends need a `testData` path only when tests read files from `getTestDataPath()`; `configureByText` tests don't. If you hit "Can't determine test data path", create `src/test/testData/` or override `getRelativePath()`/`getTestDataPath()`.
- Mock JDK coverage differs per `LightProjectDescriptor` — `JAVA_LATEST` maps to an old mock JDK; use `JAVA_LATEST_WITH_LATEST_JDK`/`JAVA_17`/`JAVA_21` when tests need modern JDK classes (`java.nio.file`, records, etc.).

## Layer 3 — UI and IDE-level tests

- **Starter/UI tests** (`testUi` task, `ide-starter` framework) drive a real IDE for tool windows, dialogs, notifications, and end-to-end flows. Use for automatable UI behaviour; keep the built-in `testUi` source set conventions.
- Custom IDE tests beyond the default `test` task can be registered via `intellijPlatformTesting.testIde.registering { ... }` (including targeting a *different* IDE version than the compile target).
- Some things still can't be automated: marketplace zip loading quirks, real multi-product installs, signing. Keep a short manual smoke checklist per release.

## Icons and binary resources

Icon bugs are silent — a missing file or bad reference renders a fallback/blank icon, not an error. Verify them deliberately:

- **Load test** (unit or fixture): `IconLoader.getIcon("/icons/x.svg", MyIcons::class.java)` returns non-null with expected `iconWidth`/`iconHeight`; rasterize via `ImageUtil.toBufferedImage(icon)` and assert it isn't fully transparent — catches SVGs that parse but render blank.
- **Reference audit**: every `icon=` attribute in `plugin.xml` matches one of the three legal forms (leading-slash path, top-level `icons` package constant, FQN constant, or `AllIcons.*`). No `icon` attribute on `<idea-plugin>` itself.
- **Naming audit**: dark/HiDPI variants follow `name_dark.svg` / `name@2x.svg` / `name@2x_dark.svg` in the same directory.
- **Built zip**: `unzip -l` shows `*/META-INF/pluginIcon.svg` (+ `_dark`) and all referenced `icons/*.svg`; nothing referenced is missing from the jar.
- **IDE check**: Plugin DevKit *Plugin Logo* and *plugin.xml validity* inspections; Plugin Verifier/`verifyPluginStructure` for descriptor problems. Remember `IconLoader` caches by URL — a stale icon during development usually means restart, not a code bug.

## Performance budgets

Editor plugins run inside the user's IDE — latency is a product feature.

- Define budgets per operation (e.g. "analysis of a file < 100 ms", "project scan < 2 s").
- Add timing assertions in tests for hot paths with generous-but-bounded thresholds to avoid CI flake.
- Debounce/coalesce work triggered by high-frequency events (document changes, caret moves). Per-file cooldowns, `MergingQueueUiExecutor`, or dirty-flag + single-flight runners prevent scan storms.
- Memory: repeated analysis must not leak PSI references, listeners, documents, or coroutine scopes. Add a loop test (run N times, assert stable memory/behaviour).
- For remote-development/split-mode plugins, add latency checks — backend round-trips dominate UX.

## What NOT to test

- Do not call real LLMs, real network, or real marketplace/license APIs in automated tests.
- Do not write tests that assert on exact log strings or volatile IDE internals.
- Do not test the IntelliJ framework itself — test *your* integration with it.
- Do not let heavy fixture/UI layers block every commit; run fast layers per-commit and heavy layers on a schedule or release branch.

## Verification ladder (run in order)

```bash
./gradlew test                                  # unit + fixture tests
./gradlew buildPlugin                           # produces build/distributions/*.zip
./gradlew verifyPluginProjectConfiguration      # plugin.xml/Gradle consistency
./gradlew verifyPluginStructure                 # structural checks on the plugin
./gradlew verifyPlugin                          # Plugin Verifier vs configured IDEs (mandatory before publish)
./gradlew runIde                                # manual smoke in sandboxed IDE
./gradlew testUi                                # Starter UI tests, if configured
# then inspect the built plugin.xml inside the zip — see ci-and-packaging.md
```
