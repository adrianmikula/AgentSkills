# CI, Compatibility, and Packaging

## The two-source-of-truth problem

Compatibility and version metadata live in **both** `plugin.xml` and `build.gradle.kts` (`patchPluginXml`). The Gradle task **overwrites** the XML values at build time. Consequences:

- Editing only `plugin.xml` may have no effect on the built plugin.
- Editing only Gradle properties may leave `plugin.xml` looking correct while the artifact differs.
- **Always verify the built `plugin.xml` inside `build/distributions/*.zip`** — that is what users and the Marketplace actually see.

## since-build / until-build mechanics

- `since-build` = minimum IDE version, expressed as a **build number** (e.g. `242`, `242.*`, `251.1234`). Build numbers ≠ marketing versions. Reference table:

  | IDE version | Build number |
  |-------------|--------------|
  | 2023.1      | 231          |
  | 2023.2      | 232          |
  | 2023.3      | 233          |
  | 2024.1      | 241          |
  | 2024.2      | 242          |
  | 2024.3      | 243          |
  | 2025.1      | 251          |

  (Verify current numbers against JetBrains docs — new releases add rows.)

- **Open-ended compatibility**: omit `until-build` entirely. In Gradle 2.x, `untilBuild` accepts a provider; an empty string `""` can produce a literal empty attribute or a capped range in the Marketplace UI. The reliable pattern is:

  ```kotlin
  patchPluginXml {
      sinceBuild.set(providers.gradleProperty("intellij.sinceBuild").orElse("<default>"))
      untilBuild.set(providers.gradleProperty("intellij.untilBuild").let { provider { null } })
  }
  ```

  Passing `-Pintellij.untilBuild=251.*` then caps the range; omitting it yields open-ended.

- Keep `since-build` format consistent (`242` vs `242.*` both appear in the wild; pick one and document it).

## Verifying the built artifact

Add this to CI after `buildPlugin`:

```bash
ZIP=$(ls build/distributions/*.zip | head -1)
unzip -p "$ZIP" '*/META-INF/plugin.xml' | grep -E 'idea-version|<version>'
# Assert: since-build == expected, no unexpected until-build, version == gradle version
unzip -l "$ZIP"   # sanity-check icons, plugin.xml, bundled libs are present
```

Also run `./gradlew verifyPlugin` (structures/signature checks) when the plugin is signed or uses bundled libs.

Wire the artifact inspection into CI so a bad `plugin.xml` fails the build, not the marketplace review:

```yaml
- run: ./gradlew buildPlugin
- name: Verify built plugin.xml
  run: |
    ZIP=$(ls build/distributions/*.zip | head -1)
    unzip -p "$ZIP" '*/META-INF/plugin.xml' | grep -E 'idea-version|<version>'
    unzip -l "$ZIP" | grep -E 'pluginIcon|\.properties'   # sanity-check resources shipped
```

## Multi-version CI matrix

Options, simplest first:

1. **Gradle-property matrix** — expose `intellij.sinceBuild`/IDE version as a property and run the job matrix over it. Requires your `dependencies { intellijPlatform { create("IC", ...) } }` block to read the property.
2. **Multiple IDE dependencies** — declare several `create("IC", "...")` entries; the plugin compiles/tests against each where supported. Heavier; use when you genuinely multi-target.
3. **Separate jobs per IDE major** — cleanest isolation; each downloads its own IDE artifacts (cache them — IDE downloads are hundreds of MB).

Recommended CI shape:

```yaml
jobs:
  test:
    strategy:
      matrix:
        ide: ["2024.2", "2025.1"]   # your supported floor + current
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { java-version: "17", distribution: "temurin" }
      - run: ./gradlew test -Pintellij.ideVersion=${{ matrix.ide }}
      - run: ./gradlew buildPlugin
      - run: ./gradlew verifyPlugin   # optional
```

Rules:

- Cache `~/.gradle` **and** the IntelliJ artifact cache between runs; uncached IDE downloads dominate CI time.
- Test the **minimum supported** IDE version and the **latest** — middle versions rarely break independently.
- Headless Linux CI is fine for tests/builds; UI/smoke tests need the sandboxed `runIde` which is harder to automate — keep those manual or on a dedicated runner.

## Marketplace packaging checklist

Before upload:

- [ ] `buildPlugin` zip builds cleanly; filename is `<name>-<version>.zip`.
- [ ] Built `plugin.xml`: correct `since-build`, open-ended `until-build` (if intended), `<version>` matches release, `<change-notes>` updated.
- [ ] All third-party deps either bundled or declared as plugin dependencies (`<depends>`/`bundledPlugin`) — missing deps = `NoClassDefFoundError` for users.
- [ ] Native libs (if any) ship for all target OS/arch or are gated.
- [ ] No demo code, test fixtures, `.git`, docs drafts, or secrets inside the zip.
- [ ] Icons present at required sizes; description accurate.
- [ ] Signed/obfuscated if required by your licensing model.
- [ ] `<product-descriptor>` fields correct for paid plugins (code format, release-date `YYYYMMDD`, release-version).
- [ ] Changelog/release notes written; version bumped in the single source of truth.

## Deprecation and API drift

The platform deprecates APIs continuously. When raising `since-build`:

- Re-audit all extension points and APIs used — deprecation is relative to the *oldest* supported IDE.
- Replace deprecated registration with current equivalents (see platform-patterns-and-gotchas.md).
- Re-run the full test ladder on the new floor.
