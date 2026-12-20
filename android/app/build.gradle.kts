plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.chaquo.python")
}

val flutterPlatforms = (project.findProperty("target-platform") as? String)
    ?.split(",") ?: listOf("android-arm64", "android-x64")

android {
    namespace = "com.example.volnaya"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.volnaya"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // Dependencies may contain native libraries for ABIs which Flutter did not
    // build. Exclude partial architectures so Android cannot select one which
    // lacks libflutter.so or libapp.so.
    packaging {
        jniLibs {
            excludes += "**/armeabi-v7a/**"
            if ("android-arm64" !in flutterPlatforms) excludes += "**/arm64-v8a/**"
            if ("android-x64" !in flutterPlatforms) excludes += "**/x86_64/**"
        }
    }
}

chaquopy {
    defaultConfig {
        version = "3.12"
        pip {
            install("yt-dlp==2026.7.4")
            install("ytmusicapi==1.12.3")
        }
    }
}

flutter {
    source = "../.."
}
