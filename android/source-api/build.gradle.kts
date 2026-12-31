plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

// Vendored Mihon source-api (Apache-2.0, see spike/host/LICENSE-source-api.txt)
// plus our minimal host layer, so real Mihon extension APKs can be loaded by
// the Flutter app through the Kotlin bridge.
//
// Versions match upstream Mihon (gradle/libs.versions.toml in
// mihon-translate) for every type extensions link against: a mismatched
// kotlinx-serialization / xmlutil / QuickJS ABI would break extension
// classes at load time, so bump these together with upstream.
android {
    namespace = "eu.kanade.tachiyomi.source"
    compileSdk = 37

    defaultConfig {
        minSdk = 26
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // `api`, not `implementation`: these types are part of the host surface
    // extensions (and the app bridge) compile and link against.
    api("com.squareup.okhttp3:okhttp:5.5.1")
    api("com.squareup.okhttp3:okhttp-brotli:5.5.1")
    api("com.squareup.okhttp3:okhttp-zstd:5.5.1")
    api("io.reactivex:rxjava:1.3.8")
    api("org.jsoup:jsoup:1.18.3")
    api("uy.kohesive.injekt:injekt-core:1.16.1")
    api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    api("org.jetbrains.kotlinx:kotlinx-serialization-protobuf:1.13.0")
    api("io.github.pdvrieze.xmlutil:core-android:1.0.2")
    api("io.github.pdvrieze.xmlutil:serialization:1.0.2")
    // JavaScriptEngine backing store; same JitPack artifact upstream uses.
    // Repository is declared in android/settings.gradle.kts.
    api("com.github.zhanghai.quickjs-java:quickjs-android:547f5b1597")
    api("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    api("androidx.preference:preference-ktx:1.2.1")
    api("androidx.compose.runtime:runtime:1.9.0")
}
