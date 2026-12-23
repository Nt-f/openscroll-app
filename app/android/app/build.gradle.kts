plugins {
    id("com.android.application")
    // Writes the AppFunctions service from LearningFunctions.kt.
    id("com.google.devtools.ksp")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The APKs from the site (.github/workflows/flutter.yml), signed with the
// release key, which update themselves; and every other build, which does not.
val direct = providers.gradleProperty("openscrollDirect").isPresent
val keystore: String? = System.getenv("OPENSCROLL_KEYSTORE")

android {
    namespace = "ink.openscroll"
    // flutter_local_notifications 23 (and the androidx.core it brings) is
    // built against API 37. Only what the app compiles against; targetSdk,
    // and so runtime behaviour, stays Flutter's.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications schedules with java.time, which older
        // Android has only through desugaring.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions.unitTests.isIncludeAndroidResources = true

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ink.openscroll"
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
    }

    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("OPENSCROLL_KEYSTORE_PASSWORD")
                keyAlias = "openscroll"
                keyPassword = System.getenv("OPENSCROLL_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Without the release key (a developer's machine), the debug one,
            // so `flutter run --release` works. A copy signed with one cannot
            // be updated by a copy signed with the other.
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
        }
    }

    if (direct) {
        sourceSets.getByName("release") {
            manifest.srcFile("src/direct/AndroidManifest.xml")
            res.directories.add("src/direct/res")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // The day's learning as functions an assistant can call (LearningFunctions.kt).
    implementation("androidx.appfunctions:appfunctions:1.0.0")
    ksp("androidx.appfunctions:appfunctions-compiler:1.0.0")
    // The widgets, links and shortcuts, tested against Android itself on the
    // desktop: ./gradlew :app:testDebugUnitTest
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}
