plugins {
    id("com.android.application") version "8.13.2"
    id("org.jetbrains.kotlin.android") version "2.2.21"
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.21"
}

android {
    namespace = "com.coder.agents"
    compileSdk = 36
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = "com.coder.agents"
        minSdk = 33
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
    }

    sourceSets.getByName("main").assets.srcDir("../../shared/rendering/assets")
    sourceSets.getByName("test").resources.srcDirs(
        "../../shared/fixtures", "../../shared/goldens", "src/main/assets",
    )
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.12.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.runtime:runtime-retain")
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.javascriptengine:javascriptengine:1.1.1")
    implementation("androidx.activity:activity-compose:1.12.2")
    implementation("androidx.glance:glance-appwidget:1.2.0")
    implementation("androidx.window:window:1.5.0")
    implementation("androidx.browser:browser:1.9.0")
    implementation("net.openid:appauth:0.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.10.0")
    implementation("androidx.navigation:navigation-compose:2.9.6")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.commonmark:commonmark:0.33.0")
    implementation("org.nibor.autolink:autolink:0.12.0")
    implementation("org.commonmark:commonmark-ext-footnotes:0.33.0")
    implementation("org.commonmark:commonmark-ext-gfm-strikethrough:0.33.0")
    implementation("org.commonmark:commonmark-ext-gfm-tables:0.33.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
    testImplementation("org.json:json:20250517")
}
