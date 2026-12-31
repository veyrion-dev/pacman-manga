pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

// Dependency repositories live here (not in the root build file) because
// the extension host needs JitPack for the QuickJS artifact upstream Mihon
// uses (com.github.zhanghai.quickjs-java:quickjs-android). PREFER_SETTINGS
// makes these win over the allprojects repositories in android/build.gradle.kts.
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://jitpack.io") }
        // Flutter engine artifacts (io.flutter:flutter_embedding_*):
        // PREFER_SETTINGS ignores the project repositories the Flutter
        // Gradle plugin adds, so plugin subprojects (android_file_picker)
        // cannot resolve the embedding unless it is declared here too.
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("com.android.library") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
include(":source-api")
