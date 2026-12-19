plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services") apply false
}

// The permanent key is supplied outside source control (CI secrets or a
// developer-owned local environment). Never fall back to the debug key.
// Firebase is intentionally not linked to the former school's production project.
// Allow an unconfigured debug build; require a real MavoSchool configuration for release.
val firebaseConfig = file("google-services.json")
if (firebaseConfig.isFile) {
    val config = groovy.json.JsonSlurper().parse(firebaseConfig) as Map<*, *>
    val projectInfo = config["project_info"] as? Map<*, *>
    check(projectInfo?.get("project_id") != "suffah-high-school") {
        "Do not use the Suffah production Firebase project for MavoSchool."
    }
    val clients = config["client"] as? List<*>
    check(clients.orEmpty().any { client ->
        val info = (client as? Map<*, *>)?.get("client_info") as? Map<*, *>
        val androidInfo = info?.get("android_client_info") as? Map<*, *>
        androidInfo?.get("package_name") == "com.kmavo.mavoschool"
    }) { "google-services.json must register com.kmavo.mavoschool." }
    apply(plugin = "com.google.gms.google-services")
}

val releaseKeystorePath = System.getenv("MAVOSCHOOL_RELEASE_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val releaseKeystorePassword = System.getenv("MAVOSCHOOL_RELEASE_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
val releaseSigningReady = releaseKeystorePath != null && releaseKeystorePassword != null

android {
    namespace = "com.kmavo.mavoschool"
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
        applicationId = "com.kmavo.mavoschool"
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
                keyAlias = "mavoschool-release"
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
        check(firebaseConfig.isFile) { "Configure a separate MavoSchool Firebase project before building release." }
        check(releaseSigningReady) {
            "Configure MAVOSCHOOL_RELEASE_KEYSTORE_PATH and MAVOSCHOOL_RELEASE_KEYSTORE_PASSWORD (alias mavoschool-release)."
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
