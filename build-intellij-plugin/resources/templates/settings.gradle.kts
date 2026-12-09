import org.jetbrains.intellij.platform.gradle.extensions.intellijPlatform
import org.gradle.api.initialization.resolve.RepositoriesMode

pluginManagement {
    repositories {
        mavenCentral()
        gradlePluginPortal()
    }

    plugins {
        // Kotlin support — remove this line (and kotlin("jvm") in
        // build.gradle.kts) for a Java-only plugin.
        id("org.jetbrains.kotlin.jvm") version "2.4.21"
    }
}

plugins {
    // IntelliJ Platform Gradle Plugin 2.x settings plugin — provides the
    // intellijPlatform repositories extension below and lets build.gradle.kts
    // apply org.jetbrains.intellij.platform without repeating the version.
    id("org.jetbrains.intellij.platform.settings") version "2.20.1"
}

rootProject.name = "TODO-plugin-name"

// Centralise repositories so project build scripts can't add their own
// (FAIL_ON_PROJECT_REPOS catches accidental repositories {} blocks).
dependencyResolutionManagement {
    repositoriesMode = RepositoriesMode.FAIL_ON_PROJECT_REPOS
    repositories {
        mavenCentral()

        // IntelliJ Platform artifacts (IDE distributions, bundled plugins,
        // test frameworks). Provided by the settings plugin above.
        intellijPlatform {
            defaultRepositories()
        }
    }
}
