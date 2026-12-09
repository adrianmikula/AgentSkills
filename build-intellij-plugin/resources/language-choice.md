# Language Choice: Java vs Kotlin

Java and Kotlin are both first-class choices for IntelliJ Platform plugins. The platform itself is Java-based, Kotlin is the ecosystem default for new plugins, and mixing is possible but should be deliberate. Choose before scaffolding and record the decision in `docs/architecture.md` or `AGENTS.md`.

## Decision rule

- **Default to Kotlin** for new plugins unless the team, dependencies, or target products make Java clearly better.
- **Choose Java** when the plugin is small, heavily interops with Java-only libraries/APIs, maintained by a Java-only team, or when avoiding Kotlin metadata/coroutine complexity matters more than brevity.
- **Do not mix languages casually.** If a plugin needs both, keep module/source-set boundaries clean and test each side independently.

## Kotlin

### Pros

- Ecosystem default: official templates, samples, and many JetBrains plugins use Kotlin.
- Concise for UI, state machines, DSL-ish configuration, and service implementations.
- Coroutines/Flow fit platform async work (`Dispatchers.EDT`, `Dispatchers.Default`, `Dispatchers.IO`, suspending `readAction`) better than callback-heavy Java.
- Null-safety, data classes, sealed interfaces, extension functions, and `when` reduce boilerplate.
- Better fit for complex editor features, inspections, custom language support, and long-lived services.

### Cons

- Adds Kotlin compile toolchain, metadata, and stdlib compatibility concerns. Keep `kotlin.stdlib.default.dependency=false` and align Kotlin/Gradle/IntelliJ Platform Gradle Plugin versions.
- Coroutines are easy to misuse if dispatchers, cancellation, and structured concurrency are not understood.
- Java interop can be awkward around platform types, default arguments, overloads, and `@NotNull`/`@Nullable` contracts.
- Some IntelliJ APIs are still clearer in Java sources/Javadoc; Kotlin callers must translate signatures carefully.
- Plugin Verifier and stack traces can be noisier for Kotlin metadata and suspending functions.

### Kotlin-specific rules

- Apply `kotlin("jvm")` in `plugins` and keep `kotlin.stdlib.default.dependency=false` in `gradle.properties`.
- Do not hardcode `jvmTarget`/`options.release` blindly; let the IntelliJ Platform Gradle Plugin configure the toolchain from the target IDE or pin it deliberately from the platform's Java version table.
- Prefer suspending `readAction`, `withContext(Dispatchers.IO/Default)`, and structured coroutine scopes injected into services.
- Use `@Service` light services for internal Kotlin services; avoid constructor injection of other services.
- Externalize UI strings to `messages*.properties`; Kotlin string templates must not leak untranslated text.

## Java

### Pros

- No extra language runtime assumptions beyond the JDK and IntelliJ Platform APIs.
- Simplest interop with Java-only libraries, annotations, and older IntelliJ samples.
- Lower cognitive load for Java-only teams and easier onboarding for contributors who do not know Kotlin.
- Explicit nullability via `@NotNull`/`@Nullable` and no Kotlin metadata in stack traces.
- Often smaller/simpler for small plugins, actions, listeners, and thin wrappers around platform APIs.

### Cons

- More verbose for UI construction, state handling, collections, and async orchestration.
- Coroutines are available but less ergonomic; callback/`CompletableFuture`/`ApplicationManager.invokeLater` patterns are easier to get wrong.
- Modern IntelliJ code samples are increasingly Kotlin-first, so some examples need translation.
- Data modeling, sealed hierarchies, and extension-style helpers require more boilerplate.

### Java-specific rules

- The Platform plugin already applies the Java base; do not add `kotlin("jvm")` for a Java-only plugin.
- Annotate parameters/returns with `@NotNull`/`@Nullable` where the API contract matters.
- Use `ReadAction.compute`, `ApplicationManager.getApplication().invokeLater`, `Task.Backgroundable`, and explicit executors carefully; do not assume Kotlin coroutine helpers exist.
- For async work, prefer platform APIs (`Task.Backgroundable`, `ProgressManager`, `ApplicationManager`) or a deliberately owned executor with clear shutdown/disposal.
- Keep service classes `final`, avoid heavy constructors, and use `@Service`/`@State` annotations where supported.

## Interop and mixed codebases

- If Java and Kotlin must coexist, choose one primary language and isolate the other to a small module or boundary (for example, a Java library adapter used by Kotlin plugin code).
- Keep public plugin API surfaces in one language when possible; translating Kotlin default arguments or suspend functions into Java call sites is a common source of bugs.
- Test the interop boundary explicitly: Java calling Kotlin suspend functions, Kotlin calling Java platform types, and annotations/nullability across the boundary.
- Do not split a single feature across languages without a documented reason; it doubles review surface and makes ownership unclear.

## Testing implications

- Pure JVM tests can use JUnit 5 in either language; kotlin-test is optional for Kotlin and not needed for Java.
- Fixture tests should use the same language as the code under test where practical, but Java fixture tests can exercise Kotlin plugin code and vice versa.
- For Java PSI fixture tests, declare `TestFrameworkType.Platform`, `TestFrameworkType.Plugin.Java`, and the appropriate JUnit/test-framework variant for the fixture base class (see `testing-and-verification.md`).
- Kotlin coroutine code needs deterministic tests: inject/test dispatchers or use `runTest`/`runBlocking` only at boundaries; never leave real `Dispatchers.Default` work unawaited in fixture teardown.

## Build and packaging implications

- Kotlin plugins must keep Kotlin/Gradle/plugin versions compatible; check the IntelliJ Platform Gradle Plugin and Kotlin release notes before upgrading.
- Java plugins should still pin the Gradle wrapper and target the platform's required Java toolchain version; do not assume Java 17 is correct for every `since-build`.
- Either language can produce marketplace zips via `buildPlugin`; signing, Plugin Verifier, and marketplace rules are language-independent.
- Obfuscation/toolchain choices differ by language; if obfuscating paid plugins, verify Kotlin metadata and Java bytecode both survive the pipeline.
