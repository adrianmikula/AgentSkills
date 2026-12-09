// NOTE: this DSL is valid for IntelliJ Platform Gradle Plugin 2.x, but the
// settings file evolves quickly — check the current JetBrains template before
// scaffolding (newer releases add org.jetbrains.intellij.platform.settings and
// dependencyResolutionManagement support).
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
    id("org.jetbrains.intellij.platform") version "2.13.1" apply false
    kotlin("jvm") version "2.3.0" apply false
}

rootProject.name = "TODO-plugin-name"
