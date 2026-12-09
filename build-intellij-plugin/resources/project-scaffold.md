# Project Scaffold and Conventions

## Language first

Before scaffolding, choose **Java or Kotlin** using `resources/language-choice.md` and record the decision in `docs/architecture.md` or `AGENTS.md`. Everything below is language-neutral: source roots change (`src/main/java` vs `src/main/kotlin`), Gradle adds or omits `kotlin("jvm")`, and tests mirror the same language. Do not mix languages casually.

## Repository layout

```text
src/main/java/<groupId>/<pluginName>/     # Java plugin code, organised by feature
# or
src/main/kotlin/<groupId>/<pluginName>/   # Kotlin plugin code, organised by feature
  actions/        # AnAction implementations
  ui/             # tool windows, dialogs, renderers
  services/       # project/application services
  listeners/      # editor/project listeners
  settings/       # configurable settings (PersistentStateComponent)
src/main/resources/
  META-INF/plugin.xml
  icons/          # svg + png fallbacks at required sizes
  messages*.properties  # externalized UI strings
  config/         # optional user-facing config templates
src/test/java/<package>/     # Java unit + fixture tests
# or
src/test/kotlin/<package>/   # Kotlin unit + fixture tests
docs/
  COMMANDS.md     # copy-pasteable agent command catalogue
  COMMON_ISSUES.md# recurring failures and their fixes
.gitignore        # build/, .gradle/, .intellijPlatform/, .idea/, *.zip, IDE caches
```

Rules:

- Organise by feature/extension-point, not by class type.
- Externalize all user-facing strings to `messages*.properties` — never hardcode UI text in code.
- Keep plugin code free of demo/example classes in `src/main`; examples live in `src/test` fixtures or `docs/`.
- Exactly **one** `plugin.xml`, at `src/main/resources/META-INF/plugin.xml`. Never duplicate it elsewhere.
- **One build system per repo.** Delete stale alternative build descriptors (`pom.xml`, Groovy `build.gradle` leftovers) — agents and reviewers can't tell which is authoritative.
- Include a `.gitignore` covering `build/`, `.gradle/`, `out/`, `.intellijPlatform/` (sandbox + caches), `.idea/`, `*.iml`, `*.zip`, and IDE distribution caches. See `resources/templates/.gitignore`.
- One distributable plugin per repository unless there is a deliberate multi-module build. For complex plugins, the root project applies `org.jetbrains.intellij.platform`; submodules with platform-dependent code apply `org.jetbrains.intellij.platform.module` and are packaged under `lib/modules/` (or merged with `pluginComposedModule`). Prefer separate repos/PRs for separate marketplace listings.
- Include the Gradle wrapper (`gradlew`, `gradle/wrapper/`) and commit it. Do not rely on a system Gradle install — the IntelliJ Platform Gradle Plugin 2.x requires Gradle 9+.

## Build system: IntelliJ Platform Gradle Plugin 2.x

Use Kotlin DSL with the current 2.x plugin (`org.jetbrains.intellij.platform`). Do NOT copy examples using the legacy `org.jetbrains.intellij` 1.x plugin (`intellij { version.set(...) }`, `type.set("IC")`, `sandboxDir`) — that DSL was removed.

Requirements for the plugin itself (not the target IDE): Gradle 9.0+, Java 17 runtime for Gradle, target IntelliJ Platform 2023.3+. The plugin configures the Java toolchain language version from the target platform by default; override deliberately only when you must support older JBRs.

### `settings.gradle.kts` (recommended pattern)

```kotlin
import org.jetbrains.intellij.platform.gradle.extensions.intellijPlatform

pluginManagement {
    repositories {
        mavenCentral()
        gradlePluginPortal()
    }
    plugins {
        id("org.jetbrains.kotlin.jvm") version "2.4.21"   // omit for Java-only plugins
    }
}

plugins {
    id("org.jetbrains.intellij.platform.settings") version "2.20.1"
}

rootProject.name = "<plugin-name>"

dependencyResolutionManagement {
    repositoriesMode = RepositoriesMode.FAIL_ON_PROJECT_REPOS
    repositories {
        mavenCentral()
        intellijPlatform { defaultRepositories() }
    }
}
```

Notes:

- The Settings plugin lets `build.gradle.kts` apply `org.jetbrains.intellij.platform` **without repeating the version** — this is the current recommended setup and avoids "plugin already on classpath" errors.
- If you don't use `dependencyResolutionManagement`, you can instead put `repositories { mavenCentral(); intellijPlatform { defaultRepositories() } }` in `build.gradle.kts` and apply the platform plugin with an explicit version. Pick one pattern; don't mix.
- Keep the plugin version in `settings.gradle.kts` (or wherever it is declared) current — check the JetBrains template before scaffolding.

### `build.gradle.kts` essentials

```kotlin
import org.jetbrains.intellij.platform.gradle.TestFrameworkType

plugins {
    id("org.jetbrains.intellij.platform")          // version comes from settings plugin
    kotlin("jvm")                                   // omit for Java-only plugins
}

group = "<groupId>"          // or read from gradle.properties
version = "1.0.0"            // or providers.gradleProperty("pluginVersion").get()

dependencies {
    intellijPlatform {
        intellijIdea(providers.gradleProperty("intellijPlatformVersion").orElse("2025.2"))
        // For other products use the matching helper or create(IntelliJPlatformType.*, version).
        // bundledPlugin("com.intellij.java")     // only if using Java plugin APIs
        testFramework(TestFrameworkType.Platform)
        testFramework(TestFrameworkType.Plugin.Java)  // only for Java PSI/JVM fixture tests
    }

    testImplementation(platform("org.junit:junit-bom:5.14.5"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks {
    withType<Test> {
        useJUnitPlatform()
    }
}

intellijPlatform {
    pluginConfiguration {
        ideaVersion {
            sinceBuild = providers.gradleProperty("intellij.sinceBuild").orElse("251")
            untilBuild = providers.gradleProperty("intellij.untilBuild").filter { it.isNotBlank() }
        }
    }
}
```

Notes:

- `intellijIdea("2025.2")` (or `create(IntelliJPlatformType.IntellijIdea, "2025.2")`) is the current helper — the old `create("IC", "2024.2")` product-code style still works for older products but `IntellijIdeaCommunity`/`PyCharmCommunity` are deprecated for 2025.3+; use `IntellijIdea`/`PyCharm`.
- `since-build` takes a plain build number (`251`) or full `251.x.y` — **not** `251.*`. `until-build` is the attribute that accepts `.*` (e.g. `251.*`). Leave `untilBuild` unset for open-ended compatibility; only cap it when you must.
- `intellijPlatform.pluginConfiguration` is the single source of truth for `plugin.xml` fields the build can inject (id, name, version, description, vendor, changeNotes, ideaVersion, productDescriptor). Prefer it over `tasks.patchPluginXml` ad-hoc mutation and over hand-editing generated fields in `plugin.xml`.
- `version` flows from the Gradle `version` property into the built `plugin.xml` automatically. Do not also hardcode `<version>` in `plugin.xml`.
- `kotlin.stdlib.default.dependency=false` in `gradle.properties` is conventional for platform plugins (the IDE already ships the stdlib). See `language-choice.md` for when Kotlin stdlib handling differs.
- Pin dependency versions. IntelliJ plugins ship to end users — floating versions break reproducibility and can pull incompatible libs into the sandbox.
- For Java-only plugins, drop `kotlin("jvm")` and the Kotlin plugin declaration in settings; the platform plugin already applies the Java base.

### Toolchain pinning

- **Preferred:** let the plugin configure the Java toolchain from the target IntelliJ Platform (default behavior). Override `java { toolchain { languageVersion.set(...) } }` only when you must support a specific older JBR.
- **Alternative:** a version manager (`.mise.toml`, `.tool-versions`) pinning `java = "21"` (match the platform's JBR) plus named tasks for common commands — convenient for agents, but the pin must live in one file and stay consistent with docs.
- The Gradle daemon itself needs Java 17+; contributors on older JDKs will fail before plugin code compiles.

## Versioning — single source of truth

Version numbers appear in **three** places and drift easily:

1. Gradle `version` / `pluginVersion` property (the artifact version)
2. `plugin.xml` `<version>` (injected by `patchPluginXml`/`pluginConfiguration` at build time)
3. `<product-descriptor release-version/release-date>` (Marketplace paid-plugin metadata, different scheme)

Rules:

- Keep one canonical version (Gradle property) and let `pluginConfiguration`/`patchPluginXml` patch `plugin.xml` — do not hardcode `<version>` in the descriptor.
- `<product-descriptor release-version>` uses JetBrains' numeric scheme (e.g. `20251`), not semver; `release-date` is `yyyyMMdd`. Update only on paid-plugin releases and use the exact values JetBrains provides.
- Commit messages and `<change-notes>` should record user-visible changes per release — marketplace reviewers and users rely on them.
- Sanity-check the built zip: patching does not help if the property is wrong.

## plugin.xml essentials

```xml
<idea-plugin>
  <id>com.example.myplugin</id>
  <name>My Plugin</name>
  <vendor email="..." url="...">Name</vendor>
  <description><![CDATA[...accurate capabilities only...]]></description>
  <depends>com.intellij.modules.platform</depends>
  <!-- <depends>com.intellij.modules.lang</depends> only if you need Java/Kotlin PSI -->
  <!-- <depends optional="true">com.example.other</depends> for soft deps -->
  <!-- <depends config-file="path/in/other/plugin.xml"> for conditional deps -->
  <resource-bundle>messages.MyBundle</resource-bundle>
  <extensions defaultExtensionNs="com.intellij"> ... </extensions>
  <actions> ... </actions>
  <!-- <product-descriptor> only via pluginConfiguration for paid plugins -->
  <!-- <change-notes> optional; can be injected from CHANGELOG.md -->
</idea-plugin>
```

- `<id>` is permanent once published — choose carefully; renaming later orphans reviews/ratings.
- `<depends>` controls which IDE modules/plugins must be present. Keep it in sync with Gradle `bundledPlugin`/`plugin` dependencies — drift causes `NoClassDefFoundError` or marketplace rejection.
- `<description>` must describe **implemented** capabilities only. Claiming language support you don't have is a marketplace rejection risk.
- `<vendor>` needs a real name; marketplace requires a valid email and URL for support.
- Keep XML well-formed; the IDE fails silently-ish on bad plugin.xml (plugin won't load, errors in `idea.log`).
- Do **not** put `<version>` or `<idea-version>` in the source `plugin.xml` — they are injected at build time. Hand-editing them creates two sources of truth.

## Naming and packaging

- Plugin `<id>`: reverse-domain, lowercase, stable forever.
- Display `<name>` can change, but update vendor URL/icon consistently — partial rebrands leave stale references.
- **Rename checklist:** `<id>` never changes once published, but a display-name/vendor change must sweep the whole repo — `plugin.xml` (`<name>`, `<vendor>` URL/email, `<product-descriptor code>`), UI strings, docs, marketplace metadata. Grep the old name before shipping.
- Icons: **SVG only** — there are no PNG fallbacks. Two distinct mechanisms: the plugin logo lives at `src/main/resources/META-INF/pluginIcon.svg` (+ `pluginIcon_dark.svg`, 40×40, auto-discovered — `<idea-plugin>` has no `icon` attribute), and action/toolwindow/extension icons live under `src/main/resources/icons/` with `name[_dark][@2x][_dark].svg` variants referenced via `icon="/path.svg"`, an Icons holder class, or `AllIcons`. See `platform-patterns-and-gotchas.md` → Icons for resolution rules and verification.
- The marketplace zip is produced by `./gradlew buildPlugin` into `build/distributions/`. Do not rename or re-zip manually.
- Third-party libraries go under `lib/` in the plugin or as `implementation` deps the plugin packages — never rely on the IDE's classpath for libs you ship. See `platform-patterns-and-gotchas.md` for `instrumentCode`/`externalPrefixes` rules.
