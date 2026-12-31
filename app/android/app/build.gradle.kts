import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Flutter forwards the same base64-encoded dart-defines to every build type.
// Select the native identity, Kotlin resources and Flutter UI in one place.
val buildFlags = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(',')
    .filter(String::isNotEmpty)
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
val studioEdition = "LEDGER_G=true" in buildFlags
val probe = "LEDGER_PROBE=true" in buildFlags
val useDistributionKey = "LEDGER_PUBLISH=true" in buildFlags
require(!useDistributionKey || (!probe && !studioEdition)) { "Only the main Ledger application can be signed for distribution" }
fun signingValue(name: String): String = System.getenv(name)?.takeIf { it.isNotBlank() }
    ?: error("Missing signing variable $name")

android {
    namespace = "dev.sierror.ledger"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.sierror.ledger"
        // Production is independently installable beside the pre-1.0
        // debug-signed previews. Never share the production ID with a probe.
        if (useDistributionKey) applicationIdSuffix = ".stable"
        else if (studioEdition) applicationIdSuffix = ".g"
        if (probe) applicationIdSuffix = ".probe"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Native AARs include their own ABIs. Keep only the ones the Flutter
    // engine actually targets so a partial ABI cannot be installed.
    val targets = providers.gradleProperty("target-platform").orNull?.split(',').orEmpty()
    if (targets.isNotEmpty()) {
        val abiByTarget = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val selected = targets.mapNotNull(abiByTarget::get)
        if (selected.isNotEmpty()) {
            packaging.jniLibs.excludes.addAll(
                (abiByTarget.values - selected.toSet()).map { "**/$it/*.so" }
            )
        }
    }

    if (studioEdition) {
        sourceSets.matching { it.name == "release" || it.name == "debug" || it.name == "profile" }
            .configureEach { res.srcDir("src/studio/res") }
    }

    if (useDistributionKey) {
        signingConfigs.create("distribution") {
            storeFile = file(signingValue("LEDGER_KEYSTORE"))
            storePassword = signingValue("LEDGER_STORE_PASSWORD")
            keyAlias = signingValue("LEDGER_KEY_ALIAS")
            keyPassword = signingValue("LEDGER_KEY_PASSWORD")
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (useDistributionKey) "distribution" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")
}
