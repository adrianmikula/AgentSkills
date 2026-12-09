# Testing and Verification

IntelliJ plugins need **three distinct test layers**. Plain JUnit tests alone give false confidence — they never load `plugin.xml`, never create a real `Project`, and never touch PSI.

## Layer 1 — Pure JVM unit tests (fast, deterministic)

For logic that doesn't need the IDE: scoring, parsing of your own formats, string processing, config loading, state machines.

- Keep total runtime under a few seconds; no IDE startup, no network, no filesystem outside temp dirs.
- Mock all external services (LLM clients, HTTP, filesystem). Provide a fake/stub implementation behind your own interface.
- **Fakes must be non-degenerate.** A mock that returns zeros, empty collections, or placeholder strings can make broken production code look tested. Assert that fixtures exercise the path they claim to cover (e.g. expected score > 0, expected finding present) — a test that only asserts "a result exists" will pass against a mock returning constant defaults.
- Use JUnit 5 (`useJUnitPlatform()`); kotlin-test assertions are fine.
- **Negative tests are mandatory**: for every detector/checker, add tests proving good/clean input produces *no* findings. Detectors that only have positive tests tend to over-trigger in production.
- One test class per feature area; when you add support for a new language/input type, add a dedicated test class for it (e.g. `FooParserKotlinTest`) rather than extending an existing one — keeps failures attributable.
- Use realistic fixtures: small embedded source strings or fixture files under `src/test/resources/`. Golden-file comparisons are good for structured output.
- For plugins with external dependencies, run tests against the mock/stub mode (system property or env var, wired through `runIde` `jvmArgs` for manual runs) so the suite stays deterministic with no network or credentials.

## Layer 2 — IntelliJ platform fixture tests

For anything touching PSI, editors, project model, or services. Use the platform test fixtures:

- `LightJavaCodeInsightFixtureTestCase` (or the Kotlin/Scala equivalents) for PSI + editor tests without full IDE startup — fast.
- `BasePlatformTestCase` / heavier fixtures when you need real project services.
- Configure via the IntelliJ Platform Gradle Plugin: the `test` task runs against the instrumented IDE classpath, so fixture tests work in the same `./gradlew test` invocation as unit tests.
- In tests, obtain services via `project.service<T>()` / `fixture.project`, create files via `fixture.configureByText(...)`, and always run PSI access inside `ReadAction`/`fixture.runInEdt` as the fixture requires.
- Keep fixture tests focused: one behaviour per test, deterministic, no reliance on timing or real network.

Common fixture pitfalls:

- Testing code that internally calls `ApplicationManager.getApplication().invokeLater` — assertions race the EDT. Either make the code under test synchronous/testable, or await/latch in the test.
- Services registered only in `plugin.xml` won't exist in fixture tests unless the test loads the plugin descriptor — use `@RegisterExtension`/plugin descriptor loading or register test doubles manually.
- `Disposable` leaks between tests cause flaky cross-test state; use `Disposer.register`/fixture teardown.

## Layer 3 — Manual/CI IDE smoke tests

Some things can't be unit-tested: tool window layout, notifications, real marketplace zip loading, multi-version behaviour.

- Keep a short manual smoke checklist per release: install zip into a clean IDE profile → open sample project → trigger each action → check tool window/editor feedback.
- For UI layout, prefer asserting on component structure/state over pixel screenshots.
- Record results in the release checklist; don't rely on memory.

## Performance budgets

Editor plugins run inside the user's IDE — latency is a product feature.

- Define budgets per operation (e.g. "analysis of a file < 100 ms", "project scan < 2 s").
- Add timing assertions in tests for hot paths (`measureTimeMillis`/`measureNanoTime` with generous-but-bounded thresholds to avoid CI flake).
- Debounce/coalesce work triggered by high-frequency events (document changes, caret moves). A per-file or global cooldown/cancellation mechanism prevents scan storms while typing.
- Memory: repeated analysis must not leak PSI references, listeners, or documents. Add a loop test (run N times, assert stable memory/behaviour).

## What NOT to test

- Do not call real LLMs, real network, or real marketplace APIs in automated tests.
- Do not write tests that assert on exact log strings or volatile IDE internals.
- Do not test the IntelliJ framework itself — test *your* integration with it.
- Do not let integration/smoke tests block every commit in CI; run the fast layers per-commit and the heavy layers on a schedule or release branch.

## Verification ladder (run in order)

```bash
./gradlew test                 # unit + fixture tests
./gradlew buildPlugin          # produces build/distributions/*.zip
./gradlew verifyPlugin         # structural/signature checks on the plugin (if configured)
./gradlew runIde               # manual smoke in sandboxed IDE
# then inspect the built plugin.xml inside the zip — see ci-and-packaging.md
```
