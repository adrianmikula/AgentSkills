# Project Scaffold and Conventions

## Repository layout

```text
src/main/kotlin/<groupId>/<pluginName>/
  actions/        # AnAction implementations
  ui/             # tool windows, dialogs, renderers
  services/       # project/application services
  listeners/      # editor/project listeners
  settings/       # configurable settings (PersistentStateComponent)
src/main/resources/
  META-INF/plugin.xml
  icons/          # svg + png fallbacks at required sizes
  *.properties    # externalized UI strings
  config/         # optional user-facing config templates
src/test/kotlin/<groupId>/<pluginName>/
  # unit tests + fixture tests, mirroring main packages
docs/
  COMMANDS.md     # copy-pasteable agent command catalogue
  COMMON_ISSUES.md# recurring failures and their fixes
```

Rules:

- Organise by feature/extension-point, not by class type.
- Externalize all user-facing strings to `.properties` files — never hardcode UI text in Kotlin.
- Keep plugin code free of demo/example classes in `src/main`; examples live in `src/test` fixtures or `examples/`.
- One plugin per repository unless there is a deliberate multi-module build (`intellijPlatform` supports included plugins — prefer separate repos/PRs for separate marketplace listings).

## Build system: IntelliJ Platform Gradle Plugin 2.x

Use the Kotlin DSL with the **2.x** plugin. Do NOT copy examples using the legacy `org.jetbrains.intellij` 1.x plugin (`intellij { version.set(...) }`, `type.set("IC")`, `sandboxDir`) — that DSL was removed and will fail or silently misbehave.

`settings.gradle.kts`:

```kotlin
pluginManagement {
    repositories {
        mavenCentral()
        gradlePluginPortal()
        intellijPlatform {
            defaultRepositories()
        }
    }
}
plugins {
    id("org.jetbrains.intellij.platform") version "<latest-stable-2.x>" apply false
    kotlin("jvm") version "<kotlin-version>" apply false
}
rootProject.name = "<plugin-name>"
```

`build.gradle.kts` essentials:

```kotlin
plugins {
    id("org.jetbrains.intellij.platform")
    kotlin("jvm")
}

group = "<groupId>"
version = "<version>"

repositories {
    mavenCentral()
    intellijPlatform { defaultRepositories() }
}

intellijPlatform {
    pluginConfiguration {
        name = "<Display Name>"
        version = providers.gradleProperty("pluginVersion").get()
    }
}

dependencies {
    intellijPlatform {
        create("IC", "<baseline-version>")   // e.g. create("IC", "2024.2")
        // bundledPlugin("<plugin.id>")       // if depending on another plugin
        // instrumentedPlugin("<maven coords>") // if needed
    }
    implementation("<libs>")
    testImplementation("junit:junit:<ver>")
    testImplementation("org.jetbrains.kotlin:kotlin-test:<ver>")
}

tasks {
    // JVM target — match the minimum JBR-supported level for your since-build
    withType<JavaCompile> { options.release.set(17) }
    withType<Test> { useJUnitPlatform() }

    // Compatibility range — see ci-and-packaging.md for the full contract
    patchPluginXml {
        sinceBuild.set(providers.gradleProperty("intellij.sinceBuild").orElse("<default>"))
        untilBuild.set(providers.gradleProperty("intellij.untilBuild").let { provider { null } })
    }
}
```

Notes:

- `intellijPlatform { defaultRepositories() }` is required in `repositories` for the IDE artifacts and bundled-plugin resolution.
- The IDE dependency `create("IC", "2024.2")` both provides compile classpath and is what `runIde`/tests instrument against.
- `kotlin.stdlib.default.dependency=false` in `gradle.properties` is conventional for platform plugins (the IDE already ships the stdlib).
- Pin dependency versions. IntelliJ plugins ship to end users — floating versions break reproducibility and can pull incompatible libs into the sandbox.

## Versioning — single source of truth

Version numbers appear in **three** places and drift easily:

1. `build.gradle.kts` `version = ...` (the artifact version)
2. `plugin.xml` `<version>...</version>` (what the IDE reports)
3. `<product-descriptor release-version/release-date>` (Marketplace freemium metadata)

Rules:

- Keep one canonical version (Gradle property or `version` in `build.gradle.kts`) and set `pluginConfiguration.version`/`patchPluginXml` from it so `plugin.xml` is patched at build time.
- If you patch `<version>` via Gradle, still sanity-check the built zip — patching does not help if the property is wrong.
- `<product-descriptor>` `release-version` uses a different scheme (major release number); update it only on major marketplace releases, and keep `release-date` accurate.
- Commit messages and `<change-notes>` in `plugin.xml` should record user-visible changes per release — marketplace reviewers and users rely on them.

## plugin.xml essentials

```xml
<idea-plugin>
  <id>com.example.myplugin</id>
  <name>My Plugin</name>
  <version>1.0.0</version>
  <vendor email="..." url="...">Name</vendor>
  <description><![CDATA[...accurate capabilities only...]]></description>
  <depends>com.intellij.modules.platform</depends>
  <!-- <depends>com.intellij.modules.lang</depends> if you need Java/Kotlin PSI -->
  <idea-version since-build="242.*" />
  <extensions defaultExtensionNs="com.intellij"> ... </extensions>
  <actions> ... </actions>
  <application-components>/project-components> (legacy — avoid in new plugins)</application-components>
  <change-notes><![CDATA[ ... ]]></change-notes>
</idea-plugin>
```

- `<id>` is permanent once published — choose carefully; renaming later orphans reviews/ratings.
- `<depends>` controls which IDE modules must be present. Adding a language module (`com.intellij.modules.lang`) widens requirements; only add what you use.
- `<description>` must describe **implemented** capabilities only. Claiming language support you don't have is a marketplace rejection risk and an honesty bug.
- Keep XML well-formed; the IDE fails silently-ish on bad plugin.xml (plugin won't load, errors in idea.log).

## Naming and packaging

- Plugin `<id>`: reverse-domain, lowercase, stable forever.
- Display `<name>` can change, but update vendor URL/icon consistently — partial rebrands leave stale references that confuse users and reviewers.
- Icons: provide SVG plus PNG fallbacks; the IDE uses different assets for light/dark themes and different sizes.
- The marketplace zip is produced by `./gradlew buildPlugin` into `build/distributions/`. Its root folder name must match plugin name+version; do not rename or re-zip manually.
