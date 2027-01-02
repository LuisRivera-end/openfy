plugins { alias(libs.plugins.kotlin.jvm); application }
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
java { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
sourceSets.main { java.srcDir("../app/src/main/java/app/openfy/android/provider") }
dependencies {
    implementation(libs.quickjs.jvm); implementation(libs.coroutines)
    implementation(libs.serialization); implementation(libs.okhttp)
}
application { mainClass.set("app.openfy.android.smoke.ProviderSmokeKt"); applicationDefaultJvmArgs=listOf("--enable-native-access=ALL-UNNAMED") }
tasks.named("run") { dependsOn(":app:buildProvider") }

// scripts/test-android-social.mjs starts the loopback service and supplies its address.
tasks.register<JavaExec>("socialTest") {
    dependsOn(":app:buildSocial")
    classpath = sourceSets.main.get().runtimeClasspath
    mainClass.set("app.openfy.android.smoke.SocialSmokeKt")
    jvmArgs("--enable-native-access=ALL-UNNAMED")
    args(project(":app").layout.buildDirectory.file("generated/social-assets/social/session.js").get().asFile.path,
        providers.gradleProperty("socialOrigin").getOrElse("http://127.0.0.1:0"))
}
