import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

// Validation build identity. Default values keep main's output unchanged:
//   com.tidy.app / "简物"
// TIDY_APP_ID_SUFFIX / TIDY_APP_LABEL 仅独立验证分支（feature/booksvc-app）
// 使用：CI 传 .book / 简物 Book 得到并存验证包。正式包不传 → com.tidy.app / 简物。
val appIdSuffix = System.getenv("TIDY_APP_ID_SUFFIX") ?: ""
val appLabel = System.getenv("TIDY_APP_LABEL") ?: "简物"

android {
    namespace = "com.nestback.shouna"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.tidy.app$appIdSuffix"
        manifestPlaceholders["appLabel"] = appLabel
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // minSdk = flutter.minSdkVersion
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }

}

flutter {
    source = "../.."
}

// 注意：不要加"APK 改名"类的 finalizedBy 钩子——--split-per-abi 模式下
// Flutter 工具按标准文件名（app-<abi>-release.apk）找产物，改名会导致
// "Gradle build failed to produce an .apk file" 假性失败。

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")

    // 修复启用 desugaring 后部分 Android 12L+ 设备（含 Android 16）启动闪退的问题
    implementation("androidx.window:window:1.3.0")
    implementation("androidx.window:window-java:1.3.0")
}
