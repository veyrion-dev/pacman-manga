// Vendored flutter_js 0.8.7 Android build, modernized for AGP 9 /
// Kotlin 2.4 (upstream build.gradle uses AGP 7-era DSL removed in
// AGP 9: compileSdkVersion/minSdkVersion/lintOptions and an AGP 7.3.1
// buildscript classpath). Dart/Kotlin sources are unmodified upstream.
group = "io.abner.flutter_js"
version = "1.0-SNAPSHOT"

buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.4.20")
    }
}

rootProject.allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://jitpack.io") }
    }
}

plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "io.abner.flutter_js"
    compileSdk = 37

    defaultConfig {
        minSdk = 21
        ndk {
            abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
        }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    lint {
        disable += listOf("InvalidPackage")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("org.jetbrains.kotlin:kotlin-stdlib:2.4.20")
    // QuickJS runtime AAR (upstream dependency, via JitPack).
    implementation("com.github.fast-development.android-js-runtimes:fastdev-jsruntimes-quickjs:0.3.6")
}
