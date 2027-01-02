import org.gradle.api.DefaultTask
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.TaskAction

abstract class AndroidAssetsTask : Exec() {
    @get:OutputDirectory abstract val assetsDir: DirectoryProperty
}

abstract class SyncSharedAssetTask : DefaultTask() {
    @get:InputFile abstract val sourceFile: RegularFileProperty
    @get:Input abstract val fileName: Property<String>
    @get:OutputDirectory abstract val assetsDir: DirectoryProperty

    @TaskAction
    fun sync() {
        val outDir = assetsDir.get().asFile.apply { mkdirs() }
        sourceFile.get().asFile.copyTo(outDir.resolve(fileName.get()), overwrite = true)
    }
}

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
}

val metadata = groovy.json.JsonSlurper().parseText(providers.fileContents(
    rootProject.layout.projectDirectory.file("../package.json")
).asText.get()) as Map<*, *>
val releaseStage = if (metadata["openfyStage"] == "pre-release") "pre-release" else ""
val releaseChannel = if (metadata["openfyChannel"] == "beta") "beta" else "stable"

// Before android {}: getDefaultProguardFile resolves its path from the build directory right away.
providers.gradleProperty("openfyOutput").orNull?.let { layout.buildDirectory.set(file(it).resolve("app")) }

android {
    namespace = "app.openfy.android"
    compileSdk = 37
    ndkVersion = "28.2.13676358"
    defaultConfig {
        applicationId = "app.openfy.android"
        minSdk = 29
        targetSdk = 37
        versionCode = providers.gradleProperty("openfyBuild").orElse("1798313556").get().toInt()
        require(versionCode!! in 1798313556..2100000000)
        versionName = metadata["version"] as String
        buildConfigField("String", "OPENFY_CHANNEL", "\"$releaseChannel\"")
        buildConfigField("String", "OPENFY_STAGE", "\"$releaseStage\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
    signingConfigs {
        create("production") {
            storeFile = System.getenv("OPENFY_ANDROID_KEYSTORE")?.let(::file)
            storePassword = System.getenv("OPENFY_ANDROID_STORE_PASSWORD")
            keyAlias = System.getenv("OPENFY_ANDROID_KEY_ALIAS") ?: "openfy"
            keyPassword = System.getenv("OPENFY_ANDROID_KEY_PASSWORD")
        }
    }
    buildTypes {
        debug { applicationIdSuffix = ".debug" }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName("production")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    packaging { resources.excludes += listOf("META-INF/AL2.0", "META-INF/LGPL2.1", "META-INF/INDEX.LIST") }
    testOptions { unitTests.isReturnDefaultValues = true }
    sourceSets["main"].assets.directories.clear()
    sourceSets["test"].resources.directories.add("../../tests/fixtures")
    sourceSets["test"].resources.directories.add("../../shared/locales")
    sourceSets["test"].resources.directories.add("../../shared")
    sourceSets["androidTest"].assets.directories.add("$projectDir/schemas")
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui); implementation(libs.compose.material3); implementation(libs.compose.icons)
    implementation(libs.activity); implementation(libs.lifecycle); implementation(libs.lifecycle.process); implementation(libs.viewmodel)
    implementation(libs.browser)
    implementation(libs.camera.core); implementation(libs.camera.camera2); implementation(libs.camera.lifecycle); implementation(libs.camera.view)
    implementation(libs.zxing.core)
    implementation(libs.room.runtime); implementation(libs.room.ktx); ksp(libs.room.compiler)
    implementation(libs.datastore); implementation(libs.work); implementation(libs.documentfile)
    implementation(libs.media3.player); implementation(libs.media3.session); implementation(libs.media3.okhttp)
    implementation(libs.media3.hls); implementation(libs.media3.ui)
    implementation(libs.okhttp); implementation(libs.coil); implementation(libs.coil.network)
    implementation(libs.palette)
    implementation(libs.quickjs); implementation(libs.coroutines); implementation(libs.serialization)
    implementation(libs.snakeyaml.engine)
    implementation(libs.material.color.utilities)
    testImplementation(libs.junit)
    androidTestImplementation(libs.androidx.test); androidTestImplementation(libs.test.runner)
    androidTestImplementation(libs.test.espresso); androidTestImplementation(libs.room.testing)
    androidTestImplementation(platform(libs.compose.bom)); androidTestImplementation(libs.compose.test)
    debugImplementation(libs.compose.tooling); debugImplementation(libs.compose.test.manifest)
}

ksp { arg("room.schemaLocation", "$projectDir/schemas") }

val buildRecognition by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/recognition-jni"))
    workingDir(rootProject.projectDir.parentFile.resolve("mobile/recognition"))
    inputs.files(fileTree(workingDir) { include("Cargo.*", "src/**") })
    environment("ANDROID_NDK_HOME", androidComponents.sdkComponents.sdkDirectory.get().asFile.resolve("ndk/${android.ndkVersion}"))
    environment("CARGO_TARGET_DIR", layout.buildDirectory.dir("rust-target").get().asFile)
    environment("RUSTFLAGS", "-C link-arg=-Wl,-z,max-page-size=16384")
    commandLine("cargo", "ndk", "--platform", "29", "-t", "arm64-v8a", "-t", "x86_64", "-o", assetsDir.get().asFile, "build", "--release", "--locked", "--lib")
}
val buildProvider by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/provider-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node", "scripts/build-android-provider.mjs", layout.buildDirectory.dir("generated/provider-assets/provider").get().asFile.absolutePath)
    inputs.files(file("../../mobile/recognition/NOTICE"), file("../../mobile/COPYING"), fileTree("../provider-js"),fileTree("../third-party"),fileTree("../../server/utils") { include("music-*.ts","youtube-music.ts","youtube-video.ts","youtube-catalog.ts") },file("../../package-lock.json"),file("../../scripts/build-android-provider.mjs"))
}
val buildLocales by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/locale-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node", "scripts/generate-locales.mjs", layout.buildDirectory.dir("generated/locale-assets/locales").get().asFile.absolutePath)
    inputs.files(fileTree("../../shared/locales"), file("../../scripts/generate-locales.mjs"))
}
val buildBranding by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/branding-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node", "scripts/generate-branding-assets.mjs", layout.buildDirectory.dir("generated/branding-assets/branding").get().asFile.absolutePath)
    inputs.files(file("../../shared/fonts/catalog.json"), file("../../scripts/generate-branding-assets.mjs"))
}
val syncReleaseNotes by tasks.registering(SyncSharedAssetTask::class) {
    sourceFile.set(file("../../shared/release-notes.json"))
    fileName.set("release-notes.json")
    assetsDir.set(layout.buildDirectory.dir("generated/release-notes-assets"))
}
val syncLyricIcons by tasks.registering(SyncSharedAssetTask::class) {
    sourceFile.set(file("../../shared/lyric-icons.json"))
    fileName.set("lyric-icons.json")
    assetsDir.set(layout.buildDirectory.dir("generated/lyric-icons-assets"))
}
val buildScenesPlayer by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/scenes-player-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node", "scripts/build-scenes-player.mjs",
        layout.buildDirectory.dir("generated/scenes-player-assets/scenes-player").get().asFile.absolutePath, "--mobile")
    inputs.files(fileTree("../../scenes-player"), fileTree("../../app"), fileTree("../../shared"),
        fileTree("../../public/scenes"), file("../../scripts/build-scenes-player.mjs"),
        file("../../tests/fixtures/scenes-studio-contract.json"), file("../../package-lock.json"))
}
val buildSocial by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/social-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node", "scripts/build-social.mjs",
        layout.buildDirectory.dir("generated/social-assets/social").get().asFile.absolutePath)
    inputs.files(fileTree("../../social/client"), fileTree("../../social/native"), fileTree("../../social/shared"),
        fileTree("../../social/windows"), fileTree("../../social/android"), fileTree("../../shared/utils"), fileTree("../../shared/types"),
        file("../../scripts/build-social.mjs"), file("../../package-lock.json"))
    inputs.property("socialOrigin", providers.environmentVariable("OPENFY_SOCIAL_ORIGIN").orElse(""))
}
val buildRecapPlayer by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/recap-player-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine(
        "node",
        "scripts/build-recap-player.mjs",
        layout.buildDirectory.dir("generated/recap-player-assets/recap-player").get().asFile.absolutePath,
    )
    inputs.files(
        fileTree("../../recap-player") { exclude("node_modules", "dist") },
        fileTree("../../shared/locales"),
        fileTree("../../shared/fonts"),
        fileTree("../../shared/types"),
        fileTree("../../shared/utils"),
        file("src/main/res/font/inter_regular.ttf"),
        file("src/main/res/font/inter_medium.ttf"),
        file("src/main/res/font/inter_semibold.ttf"),
        file("src/main/res/font/inter_bold.ttf"),
        file("../../public/fonts/nunito-900-latin.woff2"),
        file("../../public/fonts/nunito-900-latin-ext.woff2"),
        file("../../public/fonts/Nunito-OFL.txt"),
        file("../../scripts/build-recap-player.mjs"),
    )
}
tasks.named("preBuild") { dependsOn(buildProvider, buildLocales, buildBranding, syncReleaseNotes, syncLyricIcons, buildRecapPlayer, buildScenesPlayer, buildSocial) }
val testFixtures by tasks.registering(AndroidAssetsTask::class) {
    assetsDir.set(layout.buildDirectory.dir("generated/test-assets"))
    workingDir(rootProject.projectDir.parentFile)
    commandLine("node","scripts/create-android-fixtures.mjs",layout.buildDirectory.dir("generated/test-assets").get().asFile.absolutePath)
    inputs.files(file("../../scripts/create-android-fixtures.mjs"), file("../../tests/fixtures/recognition-pulses.txt"))
}
androidComponents.onVariants { variant ->
    variant.sources.jniLibs?.addGeneratedSourceDirectory(buildRecognition) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildProvider) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildLocales) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildBranding) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(syncReleaseNotes) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(syncLyricIcons) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildScenesPlayer) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildSocial) { it.assetsDir }
    variant.sources.assets?.addGeneratedSourceDirectory(buildRecapPlayer) { it.assetsDir }
    variant.androidTest?.sources?.assets?.addGeneratedSourceDirectory(testFixtures) { it.assetsDir }
}
