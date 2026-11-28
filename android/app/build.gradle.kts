import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Release signing lives outside git — see android/RELEASE.md.
// Create android/keystore.properties with storeFile/storePassword/keyAlias/keyPassword.
val keystoreProps = Properties().apply {
    val file = rootProject.file("keystore.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "com.engagendy.noor"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.engagendy.noor"
        minSdk = 26
        targetSdk = 36
        versionCode = 26
        versionName = "2.4.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        create("release") {
            if (keystoreProps.containsKey("storeFile")) {
                storeFile = rootProject.file(keystoreProps["storeFile"] as String)
                storePassword = keystoreProps["storePassword"] as String
                keyAlias = keystoreProps["keyAlias"] as String
                keyPassword = keystoreProps["keyPassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            // Side-by-side with the Play-signed build on test devices
            // (Play-signed installs reject locally-signed APKs of the same id).
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
        release {
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Only sign when the keystore is configured; debug builds unaffected.
            if (keystoreProps.containsKey("storeFile")) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        // Same minified + signed output as `release`, under its own id so it
        // can be smoke-tested next to the Play build (which owns the release
        // id and rejects locally-signed installs). Never uploaded.
        create("releaseTest") {
            initWith(getByName("release"))
            applicationIdSuffix = ".reltest"
            versionNameSuffix = "-reltest"
            matchingFallbacks += listOf("release")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}

// Static launcher shortcuts hard-code targetPackage in res/xml/shortcuts.xml;
// feed it the variant's real applicationId (debug is `.debug`, releaseTest
// `.reltest`) through a generated string resource.
androidComponents {
    onVariants { variant ->
        variant.resValues.put(
            variant.makeResValueKey("string", "shortcut_target_package"),
            com.android.build.api.variant.ResValue(variant.applicationId.get()),
        )
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    implementation("androidx.activity:activity-compose:1.9.3")
    // Per-app locales (Settings language switch) — AppCompatDelegate.setApplicationLocales.
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.core:core-ktx:1.15.0")
    // Home-screen widgets (next prayer + daily ayah), Compose-style.
    implementation("androidx.glance:glance-appwidget:1.1.1")
    // Prayer time calculations — same engine family as the iOS app.
    implementation("com.batoulapps.adhan:adhan:1.2.1")
    // Background Madani page-font download that survives process death
    // (MushafDownloadWorker) — unique work, network-constrained, backoff.
    implementation("androidx.work:work-runtime-ktx:2.9.0")
    // Kids mode "Forgot PIN": the device owner re-authenticates with their
    // own biometrics / screen lock (on-device only, no network, no tracking).
    implementation("androidx.biometric:biometric:1.1.0")
    debugImplementation("androidx.compose.ui:ui-tooling")
    // JVM unit tests (KidsRecordsTest). The real org.json, because
    // android.jar's copy is a stub that throws off-device.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    // On-device checks (media codecs have no JVM equivalent).
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
}
