plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val runNumber = (System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()

android {
    namespace = "com.lissy.fibcam"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.lissy.fibcam"
        minSdk = 29
        targetSdk = 35
        versionCode = runNumber
        // The readable version: the line in version.txt (e.g. 0.2) plus the build number, e.g. 0.2.18.
        versionName = rootProject.file("version.txt").takeIf { it.exists() }?.readText()?.trim()?.let { "$it.$runNumber" } ?: "0.1.$runNumber"
    }

    buildFeatures { buildConfig = true }

    // direct: sideloaded beta builds with the in-app updater (the APK behind the QR code).
    // play:   for Google Play, where Play handles updates: no updater, no install permission.
    flavorDimensions += "distribution"
    // The original app's own values; Crooked Light GL (gllab) overrides them below.
    val repoDownloads = "https://github.com/leisuresuitlissy/fibonacci-camera/releases/download/"
    defaultConfig {
        buildConfigField("boolean", "GL_LOOKS", "false")
        buildConfigField("String", "UPDATE_MANIFEST", "\"${repoDownloads}android-latest/latest.json\"")
        buildConfigField("String", "UPDATE_PREFIX", "\"$repoDownloads\"")
        buildConfigField("String", "PHOTO_DIR", "\"Pictures/Crooked Light\"")
        buildConfigField("String", "LEGACY_PHOTO_DIR", "\"Pictures/Fibonacci Camera\"")
    }
    productFlavors {
        create("direct") { dimension = "distribution"; buildConfigField("boolean", "UPDATER_ENABLED", "true") }
        create("play") { dimension = "distribution"; buildConfigField("boolean", "UPDATER_ENABLED", "false") }
        // Crooked Light GL (gl-looks-prototype branch only): the full app with every Look on OpenGL ES, installed as
        // its own app next to Crooked Light (own id, name, photo folder and download), never over it.
        // The reference build it matches is in gl-reference.txt. Its version code stays above the prototype's (1..3).
        create("gllab") {
            dimension = "distribution"; applicationIdSuffix = ".gl"
            // Lissy's version label for the GL app; the code keeps climbing so every build installs over the last
            versionCode = 1000 + runNumber
            versionName = rootProject.file("gl-reference.txt").readLines().first { it.startsWith("gl-version=") }.substringAfter("=").trim()
            // No self-updater (Google Play doesn't allow one, Lissy 6 Dec): no update checks, downloads or installs,
            // no install permission, no file provider, no internet permission (src/gllab/AndroidManifest.xml).
            buildConfigField("boolean", "UPDATER_ENABLED", "false")
            buildConfigField("boolean", "GL_LOOKS", "true")
            buildConfigField("String", "PHOTO_DIR", "\"Pictures/Crooked Light GL\"")
            buildConfigField("String", "LEGACY_PHOTO_DIR", "\"Pictures/Crooked Light GL prototype\"")
        }
    }

    // One fixed key, committed on purpose: every build is signed the same way, so a new APK
    // installs straight over the old one instead of failing with "app not installed".
    // It's a sideload key, not a Play Store key.
    signingConfigs {
        create("shared") {
            storeFile = file("fibcam.keystore")
            storePassword = "fibcam"
            keyAlias = "fibcam"
            keyPassword = "fibcam"
        }
    }

    buildTypes {
        getByName("debug") { signingConfig = signingConfigs.getByName("shared") }
        getByName("release") {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("shared")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    lint { checkReleaseBuilds = false; abortOnError = false }
    // the guide geometry is plain Kotlin; its tests run on the JVM without a device
    testOptions { unitTests.isReturnDefaultValues = true }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-ktx:1.9.3")
    val camerax = "1.4.1"
    implementation("androidx.camera:camera-core:$camerax")
    implementation("androidx.camera:camera-camera2:$camerax")
    implementation("androidx.camera:camera-lifecycle:$camerax")
    implementation("androidx.camera:camera-view:$camerax")
    testImplementation("junit:junit:4.13.2")
}
