import org.gradle.api.DefaultTask
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.TaskAction
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

abstract class GeneratePromptSource : DefaultTask() {
    @get:InputFile
    abstract val promptFile: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDirectory: DirectoryProperty

    @TaskAction
    fun generate() {
        val escaped = promptFile.get().asFile.readText()
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\r", "\\r")
            .replace("\n", "\\n")
        val output = outputDirectory.file("app/weeve/shared/GeneratedSummaryPrompt.kt").get().asFile
        output.parentFile.mkdirs()
        output.writeText(
            "package app.weeve.shared\n\n" +
                "internal const val GENERATED_SUMMARY_PROMPT: String = \"$escaped\"\n",
        )
    }
}

plugins {
    alias(libs.plugins.kotlinMultiplatform)
    alias(libs.plugins.androidKmpLibrary)
    alias(libs.plugins.kotlinSerialization)
    alias(libs.plugins.skie)
}

val generatePromptSource = tasks.register<GeneratePromptSource>("generatePromptSource") {
    promptFile.set(layout.projectDirectory.file("src/commonMain/resources/prompts/summarize-transcript.md"))
    outputDirectory.set(layout.buildDirectory.dir("generated/prompt/kotlin"))
}

kotlin {
    explicitApi()
    jvmToolchain(17)

    android {
        namespace = "app.weeve.shared"
        compileSdk = 36
        minSdk = 26
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_17)
        }
    }

    val xcframework = XCFramework("WeeveShared")
    listOf(
        iosArm64(),
        iosSimulatorArm64(),
        macosArm64()
    ).forEach { appleTarget ->
        appleTarget.binaries.framework {
            baseName = "WeeveShared"
            isStatic = true
            binaryOption("bundleId", "app.weeve.shared")
            xcframework.add(this)
        }
    }

    sourceSets {
        commonMain {
            kotlin.srcDir(generatePromptSource.map { it.outputDirectory })
        }
        commonMain.dependencies {
            implementation(libs.kotlinx.coroutines.core)
            implementation(libs.kotlinx.serialization.json)
            implementation(libs.ktor.client.content.negotiation)
            implementation(libs.ktor.client.core)
            implementation(libs.ktor.serialization.json)
        }
        appleMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        androidMain.dependencies {
            implementation(libs.ktor.client.okhttp)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
            implementation(libs.ktor.client.mock)
        }
    }
}

tasks.configureEach {
    if (name.startsWith("compile") && name.contains("Kotlin")) {
        dependsOn(generatePromptSource)
    }
}

skie {
    analytics {
        enabled.set(false)
    }
    build {
        produceDistributableFramework()
    }
}
