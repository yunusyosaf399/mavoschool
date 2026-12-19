plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// The permanent key is supplied outside source control (CI secrets or a
// developer-owned local environment). Never fall back to the debug key.
val releaseKeystorePath = System.getenv("SUFFAH_RELEASE_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val releaseKeystorePassword = System.getenv("SUFFAH_RELEASE_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
val releaseSigningReady = releaseKeystorePath != null && releaseKeystorePassword != null

android {
    namespace = "com.suffah.school.suffah_high_school"
    compileSdk = maxOf(flutter.compileSdkVersion, 36)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.suffah.school.suffah_high_school"
        minSdk = flutter.minSdkVersion
        targetSdk = maxOf(flutter.targetSdkVersion, 36)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningReady) {
            create("schoolRelease") {
                storeFile = file(releaseKeystorePath!!)
                storeType = "PKCS12"
                storePassword = releaseKeystorePassword
                keyAlias = "suffah-release"
                keyPassword = releaseKeystorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (releaseSigningReady) signingConfigs.getByName("schoolRelease") else null
        }
    }
}

// Keep local debug development working, but fail release builds without
// explicit permanent signing credentials.
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        check(releaseSigningReady) {
            "Permanent release signing is not configured. See docs/APK_UPDATES.md."
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Native background attendance worker; Firebase SDK versions are resolved
    // alongside the Flutter Firebase plugins' dependencies.
    implementation(platform("com.google.firebase:firebase-bom:34.0.0"))
    implementation("com.google.firebase:firebase-auth")
    implementation("com.google.firebase:firebase-firestore")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    // WorkManager Operation.result needs ListenableFuture on the compile classpath.
    // Firebase transitive dependencies can select the empty listenablefuture artifact;
    // use full Android Guava so the actual interface is available without duplicates.
    implementation("com.google.guava:guava:33.4.8-android")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
