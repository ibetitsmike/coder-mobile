import java.util.Properties

plugins {
    id("com.android.application") version "9.5.3"
    id("org.jetbrains.kotlin.plugin.compose") version "2.5.0"
    id("com.google.devtools.ksp") version "2.3.16"
}

val signingPropertiesPath = providers.environmentVariable("ANDROID_KEYSTORE_PROPERTIES").orNull
val signingProperties = Properties().apply {
    val propertiesFile = file(signingPropertiesPath ?: "${System.getProperty("user.home")}/.config/coder-play/keystore.properties")
    if (signingPropertiesPath != null || propertiesFile.isFile) {
        propertiesFile.inputStream().use { load(it) }
    }
}

fun signingValue(environment: String, property: String): String? =
    providers.environmentVariable(environment).orNull ?: signingProperties.getProperty(property)

val feedbackProperties = Properties().apply {
    val propertiesFile = file("${System.getProperty("user.home")}/.config/coder-play/feedback.properties")
    if (propertiesFile.isFile) {
        propertiesFile.inputStream().use { load(it) }
    }
}
val feedbackAddress = (providers.environmentVariable("CODER_FEEDBACK_ADDRESS").orNull
    ?: feedbackProperties.getProperty("address").orEmpty()).trim()
require(feedbackAddress.isEmpty() || feedbackAddress.matches(Regex("""[^@\s"\\]+@[^@\s"\\]+"""))) {
    "Feedback address must be a valid email address"
}

val releaseStoreFile = signingValue("ANDROID_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = signingValue("ANDROID_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingValue("ANDROID_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingValue("ANDROID_KEY_PASSWORD", "keyPassword")

// The icon picker reads the iOS picker's EmojiPickerData.json, copied at
// build time so the repo keeps one copy (DECISIONS P27).
val emojiDataDir = layout.buildDirectory.dir("emojiData")
val copyEmojiPickerData = tasks.register<Copy>("copyEmojiPickerData") {
    from(rootProject.file("../ios/Packages/CoderFeatures/Sources/ProjectsFeature/Resources/EmojiPickerData.json"))
    into(emojiDataDir)
}
tasks.named("preBuild") { dependsOn(copyEmojiPickerData) }

android {
    namespace = "com.coder.agents"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = "com.coder.mobile"
        minSdk = 33
        targetSdk = 36
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        versionCode = providers.gradleProperty("coderVersionCode").orNull?.let {
            requireNotNull(it.toIntOrNull()?.takeIf { code -> code in 1..2_100_000_000 }) {
                "coderVersionCode must be a positive Google Play version code"
            }
        } ?: 1
        versionName = providers.gradleProperty("coderVersionName").orNull?.also {
            require(it.isNotBlank()) { "coderVersionName must not be blank" }
        } ?: "0.1.0"
        // Settings shows the commit of a build that names one.
        val commit = providers.gradleProperty("coderCommit").orNull.orEmpty()
        require(commit.matches(Regex("([0-9a-f]{7,40}(-dirty)?)?"))) { "coderCommit must be a Git commit" }
        buildConfigField("String", "COMMIT", "\"$commit\"")
        buildConfigField("String", "FEEDBACK_ADDRESS", "\"$feedbackAddress\"")
    }

    buildTypes.getByName("release") {
        isMinifyEnabled = true
        isShrinkResources = true
        proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
    }

    val signingValues = listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
    if (signingValues.any { it != null }) {
        require(signingValues.none { it.isNullOrBlank() }) { "Incomplete Android release signing configuration" }
        val releaseSigning = signingConfigs.create("release") {
            storeFile = file(requireNotNull(releaseStoreFile))
            storePassword = releaseStorePassword
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
        }
        buildTypes.getByName("release").signingConfig = releaseSigning
    }

    val emojiData = emojiDataDir.get().asFile.path
    sourceSets.getByName("main").assets.directories.addAll(listOf(
        "../../shared/rendering/assets", "../../shared/demo/assets", "../../shared/files/scripts", emojiData,
    ))
    sourceSets.getByName("test").resources.directories.addAll(listOf(
        "../../shared/rendering/assets", "../../shared/fixtures", "../../shared/goldens", "../../shared/demo/assets", "../../shared/files/scripts", "src/main/assets", emojiData,
        "../../ios/Packages/CoderUI/Tests/DiffKitTests/WordDiffGoldens",
    ))
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.runtime:runtime-retain")
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.appfunctions:appfunctions:1.0.0")
    ksp("androidx.appfunctions:appfunctions-compiler:1.0.0")
    implementation("androidx.javascriptengine:javascriptengine:1.1.1")
    implementation("androidx.activity:activity-compose:1.12.2")
    implementation("androidx.glance:glance-appwidget:1.2.0")
    implementation("androidx.window:window:1.5.0")
    implementation("androidx.work:work-runtime:2.11.2")
    implementation("androidx.browser:browser:1.9.0")
    implementation("androidx.webkit:webkit:1.14.0")
    implementation("net.openid:appauth:0.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.10.0")
    implementation("androidx.navigation:navigation-compose:2.9.6")
    implementation("com.squareup.okhttp3:okhttp:5.5.1")
    implementation("org.connectbot:termlib:0.6.0") {
        // Declared by the library but not used in its code.
        exclude(group = "androidx.appcompat", module = "appcompat")
        exclude(group = "com.google.android.material", module = "material")
    }
    implementation("org.commonmark:commonmark:0.33.0")
    implementation("org.nibor.autolink:autolink:0.12.0")
    implementation("org.commonmark:commonmark-ext-footnotes:0.33.0")
    implementation("org.commonmark:commonmark-ext-gfm-strikethrough:0.33.0")
    implementation("org.commonmark:commonmark-ext-gfm-tables:0.33.0")
    implementation("org.snakeyaml:snakeyaml-engine:2.10")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
    testImplementation("org.json:json:20250517")
}
