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
