plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningEnvironment = mapOf(
    "WOMENRIDE_ANDROID_KEYSTORE_PATH" to providers
        .environmentVariable("WOMENRIDE_ANDROID_KEYSTORE_PATH")
        .orNull
        ?.takeIf { it.isNotBlank() },
    "WOMENRIDE_ANDROID_KEYSTORE_PASSWORD" to providers
        .environmentVariable("WOMENRIDE_ANDROID_KEYSTORE_PASSWORD")
        .orNull
        ?.takeIf { it.isNotBlank() },
    "WOMENRIDE_ANDROID_KEY_ALIAS" to providers
        .environmentVariable("WOMENRIDE_ANDROID_KEY_ALIAS")
        .orNull
        ?.takeIf { it.isNotBlank() },
    "WOMENRIDE_ANDROID_KEY_PASSWORD" to providers
        .environmentVariable("WOMENRIDE_ANDROID_KEY_PASSWORD")
        .orNull
        ?.takeIf { it.isNotBlank() },
)
val releaseKeystoreFile = releaseSigningEnvironment[
    "WOMENRIDE_ANDROID_KEYSTORE_PATH"
]?.let { file(it) }

val validateReleaseSigning = tasks.register("validateReleaseSigning") {
    doLast {
        val missingVariables = releaseSigningEnvironment
            .filterValues { it == null }
            .keys

        if (missingVariables.isNotEmpty()) {
            throw GradleException(
                "Release signing is not configured. Supply the required " +
                    "protected environment variables: " +
                    missingVariables.joinToString(),
            )
        }

        if (releaseKeystoreFile?.isFile != true) {
            throw GradleException(
                "Release signing keystore path must point to an existing file.",
            )
        }
    }
}

tasks.configureEach {
    if (
        name == "validateSigningRelease" ||
        name == "packageRelease" ||
        name == "packageReleaseBundle" ||
        name == "bundleRelease" ||
        name == "assembleRelease"
    ) {
        dependsOn(validateReleaseSigning)
    }
}

android {
    namespace = "pk.womenride.women_ride"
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
        applicationId = "pk.womenride.women_ride"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            val keystorePath = releaseSigningEnvironment[
                "WOMENRIDE_ANDROID_KEYSTORE_PATH"
            ]
            val keystorePassword = releaseSigningEnvironment[
                "WOMENRIDE_ANDROID_KEYSTORE_PASSWORD"
            ]
            val keyAlias = releaseSigningEnvironment["WOMENRIDE_ANDROID_KEY_ALIAS"]
            val keyPassword = releaseSigningEnvironment[
                "WOMENRIDE_ANDROID_KEY_PASSWORD"
            ]

            if (
                keystorePath != null &&
                keystorePassword != null &&
                keyAlias != null &&
                keyPassword != null
            ) {
                storeFile = requireNotNull(releaseKeystoreFile)
                storePassword = keystorePassword
                this.keyAlias = keyAlias
                this.keyPassword = keyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

flutter {
    source = "../.."
}
