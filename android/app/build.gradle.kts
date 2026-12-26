import java.util.Properties
import groovy.json.JsonSlurper

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingFile = rootProject.file("key.properties").takeIf { it.isFile }
    ?: file(System.getProperty("user.home") + "/.android/cue-upload/key.properties")
val uploadKey = Properties().apply {
    if (signingFile.isFile) signingFile.inputStream().use { load(it) }
}

val packDir = rootProject.file("../assets/voice")
val pack = JsonSlurper().parse(packDir.resolve("pack.json")) as Map<*, *>
val voiceEngine = pack["engine"]
if (voiceEngine == null) {
    check(packDir.walk().none { it.isFile && it.name !in setOf("pack.json", ".gitkeep") }) {
        "Disabled voice pack contains extra files"
    }
}

android {
    namespace = "com.cue.cue"
    compileSdk = 37 // permission_handler_android 14 requires 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true // flutter_local_notifications
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.cue.cue"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24 // flutter_rhwp requires 24
        // With --split-per-abi, --target-platform picks the ABIs instead; Gradle rejects both.
        if (voiceEngine == "supertonic-onnx" && !project.hasProperty("split-per-abi")) {
            ndk { abiFilters.addAll(listOf("arm64-v8a", "x86_64")) }
        }
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("upload") {
            if (signingFile.isFile) {
                storeFile = file(uploadKey.getProperty("storeFile"))
                storePassword = uploadKey.getProperty("storePassword")
                keyAlias = uploadKey.getProperty("keyAlias")
                keyPassword = uploadKey.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("upload")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        check(signingFile.isFile) { "Configure an upload key in android/key.properties for release builds" }
        check(voiceEngine == null || pack["approvedForRelease"] == true) {
            "Voice pack is not approved for release"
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
    // Korean model for on-device text recognition of scanned scripts (ML Kit).
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.23.2")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
