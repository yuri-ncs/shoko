import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Keep both the signing key and its credentials outside the checkout.
val signingFile = file(providers.environmentVariable("SHOKO_SIGNING_PROPERTIES")
    .orElse("${System.getProperty("user.home")}/.shoko-signing/release.properties").get())
val releaseKeys = Properties().apply {
    if (signingFile.isFile) signingFile.inputStream().use { load(it) }
}
val releaseConfigured = listOf("storeFile", "storePassword", "keyAlias").all {
    !releaseKeys.getProperty(it).isNullOrBlank()
}
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        check(releaseConfigured) {
            "Missing release signing settings. See CONTRIBUTING.md or set SHOKO_SIGNING_PROPERTIES."
        }
    }
}

android {
    namespace = "app.shoko.shoko"
    compileSdkVersion("android-37.0") // flutter_local_notifications requires 37; Flutter still uses 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.shoko.shoko"
        // Device probe (tool/probe): installs alongside the app, without touching its data.
        if (project.hasProperty("probe")) applicationIdSuffix = ".probe"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("production") {
            if (releaseConfigured) {
                storeFile = signingFile.resolveSibling(releaseKeys.getProperty("storeFile"))
                storeType = "PKCS12"
                storePassword = releaseKeys.getProperty("storePassword")
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = storePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("production")
            // No R8: obfuscation breaks the google_mlkit_translation plugin registration
            // (NullPointerException in onAttachedToEngine). The only cost is a larger APK.
            isMinifyEnabled = false
            isShrinkResources = false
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
