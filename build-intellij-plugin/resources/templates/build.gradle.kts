import org.jetbrains.intellij.platform.gradle.TestFrameworkType

plugins {
    // Version is declared once in settings.gradle.kts via the
    // org.jetbrains.intellij.platform.settings plugin.
    id("org.jetbrains.intellij.platform")

    // Kotlin support — remove for a Java-only plugin.
    kotlin("jvm")

    // kotlin("plugin.serialization") version "..."  // only if needed
}

// group and version come from gradle.properties — do not duplicate them here.

dependencies {
    intellijPlatform {
        // Target IDE/product. Helpers exist for all JetBrains products
        // (intellijIdea, pycharm, goLand, ...); for full control use
        // create(IntelliJPlatformType.IntellijIdea, "2025.2").
        intellijIdea(providers.gradleProperty("intellijPlatformVersion").orElse("2025.2"))

        // bundledPlugin("com.intellij.java")   // only if plugin code uses Java plugin APIs
        // plugin("com.example.other", "1.0.0") // marketplace plugin dependency
        // localPlugin(...) / compatiblePlugin(...) — see dependencies docs

        // Test frameworks — declare only what your tests use.
        testFramework(TestFrameworkType.Platform)
        testFramework(TestFrameworkType.Plugin.Java) // Java PSI/JVM fixture tests only
    }

    // Third-party libraries — pin versions; they are packaged under lib/.
    // implementation("group:artifact:1.2.3")

    // JUnit 5 (fixture + unit tests). For JUnit3/4 platform base classes
    // (LightPlatformTestCase, BasePlatformTestCase, LightJavaCodeInsightFixtureTestCase4)
    // also add junit:junit + org.junit.vintage:junit-vintage-engine below.
    testImplementation(platform("org.junit:junit-bom:5.14.5"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks {
    // JDK toolchain defaults to the target platform's Java version.
    // Override only when you must support a specific older JBR:
    // java { toolchain { languageVersion.set(JavaLanguageVersion.of(17)) } }

    withType<Test> {
        useJUnitPlatform()
        // For JUnit3/4 base classes add:
        // testRuntimeOnly("junit:junit:4.13.2")
        // testRuntimeOnly("org.junit.vintage:junit-vintage-engine")
    }
}

intellijPlatform {
    // Single source of truth for plugin.xml fields the build injects.
    // <version> and <idea-version> are patched into the built descriptor —
    // do not hardcode them in plugin.xml.
    pluginConfiguration {
        ideaVersion {
            sinceBuild = providers.gradleProperty("intellij.sinceBuild").orElse("251")
            // untilBuild stays unset (open-ended) unless a cap is needed.
            // Use "251.*" style values — the .* wildcard is valid HERE only,
            // never in since-build.
            untilBuild = providers.gradleProperty("intellij.untilBuild").filter { it.isNotBlank() }
        }
    }
}
