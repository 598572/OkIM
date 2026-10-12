plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.xzll_im_flutter_client"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.xzll_im_flutter_client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        
        // 只保留主流的 ABI
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        // patrol 测试 runner
        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
        testInstrumentationRunnerArguments["clearPackageData"] = "true"
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    // patrol: 关闭 ANDROIDX_TEST_ORCHESTRATOR（2026-07-21 改）。
    // 原因：orchestrator 依赖 androidx.test.services 的 SpeakEasyService 前台服务，
    // 在 MIUI（Mi 10 / Android 11）上 startForeground 赶不上系统宽限期被系统杀 →
    // orchestrator 报 ClientNotConnected → 测试用例永不被调度 → patrol develop 卡在
    // "Hot Restart: logs connected"（实测等 83min 也不超时）。
    // 改用默认 instrumentation 执行，patrol 单测无需 orchestrator 的用例隔离能力。
    // testOptions {
    //     execution = "ANDROIDX_TEST_ORCHESTRATOR"
    // }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // 关闭 orchestrator 后不再需要（原因见上方 testOptions 注释）
    // androidTestUtil("androidx.test:orchestrator:1.4.2")
}
