plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

// Test builds can coexist with the original app, even with another signing key.
val plusPreview = providers.gradleProperty("baseerPlus").orNull == "true"

android {
    namespace = "com.scribe_me.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.scribe_me.app"
        if (plusPreview) applicationIdSuffix = ".voice"
        manifestPlaceholders["launcherName"] = if (plusPreview) "بصير صوت" else "Baseer"
        manifestPlaceholders["launcherIcon"] = if (plusPreview) "@mipmap/baseer_plus" else "@mipmap/ic_launcher"
        manifestPlaceholders["roundLauncherIcon"] = if (plusPreview) "@mipmap/baseer_plus" else "@mipmap/ic_launcher_round"
        minSdk = 29          // typed foreground services (mic / mediaProjection)
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Language filtering is not declared here: AGP 9 removed `resourceConfigurations`
        // (it moved to `androidResources.localeFilters`) and the gain is cosmetic — all
        // bundled locales ship with the app.
    }

    signingConfigs {
        create("release") {
            // Populate from key.properties when building a store artefact.
            val props = rootProject.file("key.properties")
            if (props.exists()) {
                val lines = props.readLines()
                    .filter { it.contains("=") && !it.trimStart().startsWith("#") }
                    .associate {
                        val (k, v) = it.split("=", limit = 2)
                        k.trim() to v.trim()
                    }
                storeFile = lines["storeFile"]?.let { file(it) }
                storePassword = lines["storePassword"]
                keyAlias = lines["keyAlias"]
                keyPassword = lines["keyPassword"]
            }
        }
    }

    buildTypes {
        release {
            // Keep R8 on: the Kotlin layer is app logic, not a library surface.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = if (rootProject.file("key.properties").exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        debug {
            applicationIdSuffix = ".debug"
            isMinifyEnabled = false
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
    // Used by the host activity: ContextCompat / ActivityCompat / NotificationCompat.
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    implementation("com.google.mlkit:object-detection:17.0.2")
}
