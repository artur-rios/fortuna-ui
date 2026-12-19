import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. The keystore stays outside the repository: its path, password and
// alias come from environment variables, or from android/key.properties (git-ignored)
// for a local build. The release build (ci/release-build.sh) sets the variables from
// yggdrasil's release credentials.
//
//   FORTUNA_UI_KEYSTORE_PATH      storeFile      the keystore, absolute or relative to android/
//   FORTUNA_UI_KEYSTORE_PASSWORD  storePassword  also the key's: the keystore is PKCS12
//   FORTUNA_UI_KEY_ALIAS          keyAlias
//
// With none of them set, a release build signs with the debug key and says so at error
// level, which Flutter's quiet Gradle run (-q) still shows: such an APK must never be
// distributed, since Android only updates an app with one signed by the same key. A
// partial configuration, or a keystore that is not there, fails a release build rather
// than fall back to the debug key. Debug builds and `flutter run` are not affected.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) {
        file.inputStream().use { load(it) }
    }
}

fun signingValue(env: String, property: String): String? =
    System.getenv(env)?.takeIf { it.isNotBlank() }
        ?: keyProperties.getProperty(property)?.takeIf { it.isNotBlank() }

val releaseStorePath = signingValue("FORTUNA_UI_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = signingValue("FORTUNA_UI_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingValue("FORTUNA_UI_KEY_ALIAS", "keyAlias")

val releaseSigningValues = listOf(releaseStorePath, releaseStorePassword, releaseKeyAlias)
val hasReleaseSigning = releaseSigningValues.all { it != null }
val partialReleaseSigning = !hasReleaseSigning && releaseSigningValues.any { it != null }

android {
    namespace = "com.arturrios.fortuna_ui"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.arturrios.fortuna_ui"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The ABIs the Fortuna core is built for (fortuna-api's ci/native-android.sh):
        // devices and the emulator. Others would install and find no core to load.
        // Effective because gradle.properties sets disable-abi-filtering, without which
        // the Flutter Gradle plugin replaces this list with its own.
        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseStorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseSigning) "release" else "debug")
        }
    }
}

gradle.taskGraph.whenReady {
    if (allTasks.none { it.project == project && it.name.contains("Release") }) {
        return@whenReady
    }

    if (partialReleaseSigning) {
        throw GradleException(
            "Release signing is only partly configured. Set FORTUNA_UI_KEYSTORE_PATH, " +
                "FORTUNA_UI_KEYSTORE_PASSWORD and FORTUNA_UI_KEY_ALIAS (or storeFile, " +
                "storePassword and keyAlias in android/key.properties), or none of them " +
                "to sign with the debug key."
        )
    }

    if (hasReleaseSigning) {
        val store = rootProject.file(releaseStorePath!!)
        if (!store.exists()) {
            throw GradleException("The release keystore does not exist: ${store.path}")
        }
    } else {
        // Error level, not warn: `flutter build` runs Gradle with -q, which drops
        // warnings. The build still succeeds.
        logger.error(
            """
            |
            |==============================================================================
            |  WARNING: this release APK is signed with the DEBUG key.
            |  No release keystore is configured (FORTUNA_UI_KEYSTORE_PATH, ...PASSWORD,
            |  FORTUNA_UI_KEY_ALIAS, or android/key.properties).
            |  Do NOT distribute this APK.
            |==============================================================================
            |
            """.trimMargin()
        )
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
