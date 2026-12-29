import java.security.KeyStore

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Your own key, so an update can be installed over the last version. Without it
// the build is signed with a throwaway debug key. See "Android" in README.md.
val keystore: String? = System.getenv("ANDROID_KEYSTORE")?.takeIf { it.isNotEmpty() }

android {
    namespace = "io.github.alexnguyen96.cadence"
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.alexnguyen96.cadence"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystore != null) {
            create("release") {
                val password = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                storeFile = file(keystore)
                storePassword = password
                // The file holds one key, whatever its name.
                keyAlias = KeyStore.getInstance(file(keystore), password.toCharArray())
                    .aliases().nextElement()
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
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
