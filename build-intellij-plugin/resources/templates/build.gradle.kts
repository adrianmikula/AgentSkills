plugins {
    id("org.jetbrains.intellij.platform")
    kotlin("jvm")
    // kotlin("plugin.serialization") version "..."  // only if needed
}

group = "TODO.group.id"
version = providers.gradleProperty("pluginVersion").orElse("1.0.0").get()

repositories {
    mavenCentral()
    intellijPlatform {
        defaultRepositories()
    }
}

intellijPlatform {
    pluginConfiguration {
        name = "TODO Plugin Display Name"
    }

    tasks.runIde {
        group = "Run"
        description = "Run the plugin in IntelliJ IDEA"
        // jvmArgs("-Dmyplugin.devMode=true")  // optional dev flags
    }
}

dependencies {
    intellijPlatform {
        create("IC", providers.gradleProperty("intellij.ideVersion").orElse("2024.2").get())
        // bundledPlugin("com.example.other.plugin")   // if depending on another plugin
        // testFixtures(...)                          // if using platform test fixtures
    }

    // implementation("group:artifact:version")  // pin all third-party deps

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlin:kotlin-test:2.3.0")
    testImplementation("org.junit.vintage:junit-vintage-engine:5.10.0")
}

tasks {
    // Optional but recommended: pin the JDK via toolchain so Gradle
    // auto-provisions it (alternative: mise/.tool-versions — see
    // resources/project-scaffold.md "Toolchain pinning").
    // java {
    //     toolchain {
    //         languageVersion.set(JavaLanguageVersion.of(17))
    //     }
    // }

    withType<JavaCompile> {
        options.release.set(17)
    }

    withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile> {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }

    withType<Test> {
        useJUnitPlatform()
    }

    patchPluginXml {
        sinceBuild.set(providers.gradleProperty("intellij.sinceBuild").orElse("242"))
        untilBuild.set(providers.gradleProperty("intellij.untilBuild").let { provider { null } })
    }
}
