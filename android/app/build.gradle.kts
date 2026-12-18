plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val runNumber = (System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()

android {
    namespace = "com.lissy.fibcam"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.lissy.fibcam"
        minSdk = 29
        targetSdk = 36
        versionCode = runNumber
        // The readable version: the line in version.txt (e.g. 0.2) plus the build number, e.g. 0.2.18.
        versionName = rootProject.file("version.txt").takeIf { it.exists() }?.readText()?.trim()?.let { "$it.$runNumber" } ?: "0.1.$runNumber"
    }

    buildFeatures { buildConfig = true }

    // direct: the original app's values, kept on this branch only to run the shared unit tests.
    // gllab:  Crooked Light for Google Play (the OpenGL build): no self-updater anywhere on this branch.
    flavorDimensions += "distribution"
    defaultConfig {
        buildConfigField("boolean", "GL_LOOKS", "false")
        buildConfigField("String", "PHOTO_DIR", "\"Pictures/Crooked Light\"")
        buildConfigField("String", "LEGACY_PHOTO_DIR", "\"Pictures/Fibonacci Camera\"")
        buildConfigField("String", "LEGACY_PHOTO_DIR2", "\"Pictures/Fibonacci Camera\"")
        buildConfigField("String", "PRIVACY_POLICY_URL", "\"${rootProject.file("gl-reference.txt").readLines().first { it.startsWith("privacy-url=") }.substringAfter("=").trim()}\"")
    }
    productFlavors {
        create("direct") { dimension = "distribution" }
        // Crooked Light GL (gl-looks-prototype branch only): the full app with every Look on OpenGL ES, installed as
        // its own app next to Crooked Light (own id, name, photo folder and download), never over it.
        // The reference build it matches is in gl-reference.txt. Its version code stays above the prototype's (1..3).
        create("gllab") {
            dimension = "distribution"; applicationIdSuffix = ".gl"
            // Lissy's version label for the GL app; the code keeps climbing so every build installs over the last
            versionCode = 1000 + runNumber
            versionName = rootProject.file("gl-reference.txt").readLines().first { it.startsWith("gl-version=") }.substringAfter("=").trim()
            // Google Play release (Lissy 7 Dec): no self-updater, no photo-reading permissions. New shots go to
            // Pictures/Crooked Light; the two older GL folders stay listed so photos survive an in-place upgrade.
            buildConfigField("boolean", "GL_LOOKS", "true")
            buildConfigField("String", "PHOTO_DIR", "\"Pictures/Crooked Light\"")
            buildConfigField("String", "LEGACY_PHOTO_DIR", "\"Pictures/Crooked Light GL\"")
            buildConfigField("String", "LEGACY_PHOTO_DIR2", "\"Pictures/Crooked Light GL prototype\"")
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
        // Crooked Light QA (Lissy 10 Dec): the release build under its own id and name ("Crooked Light QA",
        // com.lissy.fibcam.gl.qa), so a sideloaded test copy sits next to the Google Play app instead of replacing it.
        // Its shots go to their own folder. Sideload only: never bundled for Play.
        create("qa") {
            initWith(getByName("release"))
            applicationIdSuffix = ".qa"
            versionNameSuffix = "-qa.$runNumber"
            matchingFallbacks += "release"
            buildConfigField("String", "PHOTO_DIR", "\"Pictures/Crooked Light QA\"")
            buildConfigField("String", "LEGACY_PHOTO_DIR", "\"Pictures/Crooked Light QA\"")
            buildConfigField("String", "LEGACY_PHOTO_DIR2", "\"Pictures/Crooked Light QA\"")
        }
    }

    // Free/Pro (Lissy 18 Dec): the simulated entitlement and its QA test controls live in src/qa only; release
    // builds compile src/release (no simulation, no test controls). Debug builds are local dev builds: simulated too.
    sourceSets { getByName("debug") { java.srcDir("src/qa/java") } }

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
