# CI, Compatibility, and Packaging

## The two-source-of-truth problem

Compatibility and version metadata live in **both** `plugin.xml` and `build.gradle.kts` (`pluginConfiguration` → `patchPluginXml`). The Gradle side **overwrites** the XML values at build time. Consequences:

- Editing only `plugin.xml` may have no effect on the built plugin.
- Editing only Gradle properties may leave `plugin.xml` looking correct while the artifact differs.
- **Always verify the built `plugin.xml` inside `build/distributions/*.zip`** — that is what users and the Marketplace actually see.

Prefer `intellijPlatform.pluginConfiguration` as the single injection point; avoid ad-hoc `tasks.patchPluginXml { }` mutation and never hand-edit generated fields (`<version>`, `<idea-version>`) in the source descriptor.

## since-build / until-build mechanics

- `since-build` = minimum IDE version, expressed as a **build number**: `251` or full `251.1234.56`. The `.*` wildcard is **not** valid here.
- `until-build` = maximum IDE version; **this** is where `.*` belongs (`251.*`). Omit it entirely for open-ended compatibility (the default in plugin 2.x — there is no implicit `MAJOR.*` cap anymore).
- Build numbers ≠ marketing versions. Reference table:

  | IDE version | Build number |
  |-------------|--------------|
  | 2023.1      | 231          |
  | 2023.2      | 232          |
  | 2023.3      | 233          |
  | 2024.1      | 241          |
  | 2024.2      | 242          |
  | 2024.3      | 243          |
  | 2025.1      | 251          |
  | 2025.2      | 252          |
  | 2026.1      | 261          |

  (Verify current numbers against JetBrains docs — new releases add rows. For 2025.3+, `IntellijIdeaCommunity`/`PyCharmCommunity` product codes are deprecated; use `IntellijIdea`/`PyCharm`.)

- Recommended Gradle wiring (property-driven, correct unset semantics):

  ```kotlin
  intellijPlatform {
      pluginConfiguration {
          ideaVersion {
              sinceBuild = providers.gradleProperty("intellij.sinceBuild").orElse("251")
              untilBuild = providers.gradleProperty("intellij.untilBuild").filter { it.isNotBlank() }
          }
      }
  }
  ```

  `intellij.untilBuild=251.*` caps the range; omitting it (or leaving it blank) yields an absent provider → open-ended. Do **not** use `.let { provider { null } }` — that always produces an empty provider regardless of the property.
- `strict-until-build="true"` on `<idea-version>` restricts the plugin to *exactly* the `until-build` branch (used for plugins that break on every new major). Only set it deliberately; it forces a plugin update per IDE release train.
- `since-build` also gates features: `nativeVariants` requires `sinceBuild >= 261`; split-mode/remote-development checks need `>= 241.14473`; some test frameworks/Starter artifacts need newer floors. Check feature floors before declaring compatibility.

## Plugin Verifier — mandatory, not optional

`verifyPlugin` runs the IntelliJ Plugin Verifier against real IDE distributions and is a **required** gate before any marketplace upload:

```kotlin
intellijPlatform {
    pluginVerification {
        ides {
            // Verify against floor, current, and latest for each target product.
            select {
                types = listOf(IntelliJPlatformType.IntellijIdea)
                channels = listOf(ProductRelease.Channel.RELEASE)
                sinceBuild = "251"          // your floor
                untilBuild = "252.*"        // optional upper bound
            }
            current()
            latest()
        }
        failureLevel = /* choose deliberately — see below */
    }
}
```

- Also run `verifyPluginProjectConfiguration` (Gradle/plugin.xml consistency) and `verifyPluginStructure` (descriptor sanity) — both are cheap and catch the most common packaging bugs.
- `failureLevel`: start with `CompatibilityProblems`+`PluginStructureWarnings`+`MissingDependencies` (i.e. `ALL` minus noisy categories you intentionally accept). Deprecated/experimental/internal API *usages* are useful signals but may be acceptable for your floor — decide per finding, don't blanket-ignore.
- `NOT_DYNAMIC` findings matter if you claim dynamic-plugin compatibility; either fix or document `<require-restart>`.
- The verifier needs IDEs resolved — `defaultRepositories()` (or `localPlatformArtifacts()`) must be on the repository list, and `pluginVerification.ides` must be configured. "No IDE resolved for verification" means one of these is missing.
- Verifier output is the evidence for marketplace review; keep it in CI logs.

## Multi-version CI matrix

`-Pintellij.ideVersion=...` only affects the build **if your Gradle script consumes that property**. It does not automatically change what `buildPlugin`/`verifyPlugin` target. Be explicit:

- **Compile floor vs test range**: compile against your `since-build` floor, but run fixture/UI tests across the supported range using `intellijPlatformTesting.testIde.registering { version = "..." }` entries or `pluginVerification.ides` for verifier coverage.
- **Verifier matrix**: `pluginVerification.ides { select { sinceBuild/untilBuild/types/channels } }` + `current()`/`latest()` covers floor→latest per product without extra Gradle properties.
- **Gradle-property matrix** works when `intellijPlatformVersion`/`intellij.sinceBuild` are read via `providers.gradleProperty` (as in the templates) — then `-P` flags genuinely change the target.
- Cache `~/.gradle` **and** the IntelliJ artifact cache (`~/.cache/intellijPlatform` / `.intellijPlatform`); uncached IDE downloads dominate CI time.
- Test the **minimum supported** IDE and the **latest** — middle versions rarely break independently. For multi-product plugins, verify each declared product.
- Headless Linux CI is fine for tests/builds/verification; `runIde`/`testUi` need sandboxed IDEs — keep manual smoke or a dedicated runner.

```yaml
jobs:
  verify:
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { java-version: "21", distribution: "temurin" }
      - run: ./gradlew test check buildPlugin
      - run: ./gradlew verifyPluginProjectConfiguration verifyPluginStructure verifyPlugin
      - name: Verify built plugin.xml
        run: |
          ZIP=$(ls build/distributions/*.zip | head -1)
          unzip -p "$ZIP" '*/META-INF/plugin.xml' | grep -E 'idea-version|<version>'
          unzip -l "$ZIP" | grep -E 'pluginIcon|\.properties|lib/'
```

## Verifying the built artifact

After `buildPlugin`:

```bash
ZIP=$(ls build/distributions/*.zip | head -1)
unzip -p "$ZIP" '*/META-INF/plugin.xml' > /tmp/plugin.xml
# Assert: since-build == expected floor, until-build absent-or-expected,
# <version> == gradle version, product/dependency metadata present.
unzip -l "$ZIP"   # icons, plugin.xml, messages*.properties, bundled libs present
```

Check inside the zip: `<idea-version since-build until-build strict-until-build>`, `<version>`, `<depends>` entries, `<product-descriptor>` (paid), `<change-notes>`, resource-bundle resolution, `lib/` contents (no duplicate/conflicting jars), and that no `build/`, `.git`, test, or sandbox files leaked in.

## Signing and obfuscation

- `signPlugin` task + `intellijPlatform.signing { certificateChain, privateKey, password }` for paid plugins (JetBrains requires signed plugins for paid distribution). Never commit keystores/passwords — use CI secrets.
- Obfuscation (e.g. via `instrumentCode`/`externalPrefixes` or a dedicated obfuscator) must preserve Kotlin metadata and service class names referenced from `plugin.xml` — keep plugin.xml-referenced classes, service impls, and extension point classes in `externalPrefixes`/exclusions.
- `verifyPluginSignature` validates signatures locally.

## Marketplace packaging checklist

Before upload:

- [ ] `buildPlugin` zip builds cleanly; filename `<name>-<version>.zip`.
- [ ] Built `plugin.xml`: correct `since-build`, intended `until-build`/`strict-until-build`, `<version>` matches release, `<change-notes>` updated.
- [ ] `verifyPlugin` passes against floor + current + latest (and every target product) with no unexplained findings.
- [ ] All third-party deps bundled or declared as plugin dependencies — missing deps = `NoClassDefFoundError` for users.
- [ ] `plugin.xml` `<depends>` and Gradle `bundledPlugin`/`plugin` deps in sync.
- [ ] Dynamic-plugin compatibility verified or `<require-restart>` documented.
- [ ] Native libs ship for all target OS/arch or are gated (`nativeVariants` needs sinceBuild ≥ 261).
- [ ] No demo code, test fixtures, `.git`, docs drafts, generated files, or secrets inside the zip.
- [ ] Logo: `META-INF/pluginIcon.svg` (+ optional `pluginIcon_dark.svg`) inside the built jar — 40×40 SVG, ≤ ~3 kB, ≥ 2 px padding (`<idea-plugin>` has no `icon` attribute; verify with `unzip -l`/`unzip -p`). Action/toolwindow `icon=` references in plugin.xml resolve (path, Icons class, or `AllIcons`) — see `platform-patterns-and-gotchas.md` → Icons.
- [ ] **EULA accepted** (mandatory for all marketplace plugins); **privacy policy** required if the plugin collects/transmits any data (including telemetry); **source code link** expected for OSS plugins.
- [ ] Screenshots for themes/settings UI where the plugin adds them.
- [ ] `<product-descriptor>` correct for paid plugins (`code`, `release-date` `yyyyMMdd`, `release-version` JetBrains scheme e.g. `20251`, `optional` semantics understood) — configured via `pluginConfiguration`, not hand-edited XML.
- [ ] Licensing flow uses `LicensingFacade`/Check License — no custom trial logic.
- [ ] First upload is **manual** via the marketplace website; subsequent uploads can use `publishPlugin` + token once the plugin exists.
- [ ] Changelog/release notes written; version bumped in the single source of truth (`gradle.properties`).

## Deprecation and API drift

The platform deprecates APIs continuously. When raising `since-build`:

- Re-audit all extension points and APIs used — deprecation is relative to the *oldest* supported IDE.
- Replace deprecated registration with current equivalents (see `platform-patterns-and-gotchas.md`).
- Re-run the full verification ladder on the new floor, including `verifyPlugin` (it flags scheduled-for-removal APIs).
