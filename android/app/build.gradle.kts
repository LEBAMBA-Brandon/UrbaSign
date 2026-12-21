import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Clé de signature, lue dans cet ordre :
//  1. variables d'environnement ANDROID_* (GitHub Actions, depuis les secrets) ;
//  2. android/key.properties (PC du développeur, ignoré par git).
// Sans clé, le build utilise la clé debug : utile pour tester, à ne pas publier.
val proprietesCle = Properties().apply {
    val fichier = rootProject.file("key.properties")
    if (fichier.exists()) fichier.inputStream().use { load(it) }
}

fun reglageCle(variable: String, propriete: String): String? =
    System.getenv(variable)?.takeIf { it.isNotBlank() }
        ?: proprietesCle.getProperty(propriete)?.takeIf { it.isNotBlank() }

val cheminCle = reglageCle("ANDROID_KEYSTORE_PATH", "storeFile")

android {
    namespace = "com.urbasign.tala"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    defaultConfig {
        applicationId = "com.urbasign.tala"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (cheminCle != null) {
            create("release") {
                storeFile = rootProject.file(cheminCle)
                storePassword = reglageCle("ANDROID_KEYSTORE_PASSWORD", "storePassword")
                keyAlias = reglageCle("ANDROID_KEY_ALIAS", "keyAlias")
                keyPassword = reglageCle("ANDROID_KEY_PASSWORD", "keyPassword")
                // Signature v1 (JAR) en plus de v2 : certains stores (APKPure, Uptodown…)
                // lisent le certificat dans META-INF et refusent l'APK sans elle.
                enableV1Signing = true
                enableV2Signing = true
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(
                if (cheminCle != null) "release" else "debug",
            )
        }
    }
}

flutter {
    source = "../.."
}

kotlin {
    jvmToolchain(21)
}
