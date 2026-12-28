plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "org.utsav.research_reader"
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
        applicationId = "org.utsav.research_reader"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val releaseStore = System.getenv("READER_KEYSTORE")
    if (releaseStore != null) {
        signingConfigs.create("distribution") {
            storeFile = file(releaseStore)
            storePassword = requireNotNull(System.getenv("READER_STORE_PASSWORD"))
            keyAlias = requireNotNull(System.getenv("READER_KEY_ALIAS"))
            keyPassword = requireNotNull(System.getenv("READER_KEY_PASSWORD"))
        }
    }

    buildTypes {
        release {
            // Local validation only. Never publish test-signed builds.
            signingConfig = signingConfigs.getByName(if (releaseStore == null) "debug" else "distribution")
        }
    }
}

flutter {
    source = "../.."
}
